import Foundation

/// Reads one file out of a ZIP archive: stored or deflated, nothing else. Pure
/// Swift with no system compression library, so it runs the same on a phone
/// and on Linux. Garmin's download service wraps an activity's FIT file in one.
public enum ZipReader {
    public struct ZipError: Error, CustomStringConvertible {
        public let description: String
    }

    /// The first file whose name ends with `suffix` (case ignored), unpacked.
    public static func file(endingWith suffix: String, in archive: [UInt8]) throws -> [UInt8] {
        var p = 0
        let wanted = suffix.lowercased()
        // Local file headers, one after another (signature PK\3\4).
        while p + 30 <= archive.count, u32(archive, p) == 0x0403_4b50 {
            let flags = u16(archive, p + 6)
            let method = u16(archive, p + 8)
            var compressed = Int(u32(archive, p + 18))
            let nameLength = Int(u16(archive, p + 26)), extraLength = Int(u16(archive, p + 28))
            let nameStart = p + 30
            guard nameStart + nameLength <= archive.count else { break }
            let name = String(decoding: archive[nameStart..<nameStart + nameLength], as: UTF8.self)
            let dataStart = nameStart + nameLength + extraLength
            if flags & 0x08 != 0 && compressed == 0 {
                // Sizes come after the data: take them from the central directory.
                compressed = try centralSize(for: name, in: archive)
            }
            guard dataStart + compressed <= archive.count else { throw ZipError(description: "the archive is cut short") }
            if name.lowercased().hasSuffix(wanted) {
                let body = Array(archive[dataStart..<dataStart + compressed])
                switch method {
                case 0: return body
                case 8: return try Inflate.inflate(body)
                default: throw ZipError(description: "the archive uses a compression this reader does not know (\(method))")
                }
            }
            p = dataStart + compressed
            if flags & 0x08 != 0, p + 4 <= archive.count, u32(archive, p) == 0x0807_4b50 { p += 16 }
            else if flags & 0x08 != 0 { p += 12 }
        }
        throw ZipError(description: "the archive has no file ending in \(suffix)")
    }

    private static func centralSize(for name: String, in a: [UInt8]) throws -> Int {
        var p = 0
        while p + 46 <= a.count {
            if u32(a, p) == 0x0201_4b50 {
                let size = Int(u32(a, p + 20))
                let n = Int(u16(a, p + 28)), e = Int(u16(a, p + 30)), c = Int(u16(a, p + 32))
                if p + 46 + n <= a.count, String(decoding: a[(p + 46)..<(p + 46 + n)], as: UTF8.self) == name { return size }
                p += 46 + n + e + c
            } else { p += 1 }
        }
        throw ZipError(description: "the archive's directory is missing")
    }

    static func u16(_ a: [UInt8], _ p: Int) -> UInt16 { UInt16(a[p]) | UInt16(a[p + 1]) << 8 }
    static func u32(_ a: [UInt8], _ p: Int) -> UInt32 {
        UInt32(a[p]) | UInt32(a[p + 1]) << 8 | UInt32(a[p + 2]) << 16 | UInt32(a[p + 3]) << 24
    }
}

/// DEFLATE (RFC 1951) decompression.
public enum Inflate {
    public struct InflateError: Error, CustomStringConvertible { public let description: String }

    private struct Bits {
        let data: [UInt8]
        var pos = 0, bit = 0
        mutating func read(_ n: Int) throws -> Int {
            var value = 0
            for i in 0..<n {
                guard pos < data.count else { throw InflateError(description: "compressed data ends early") }
                value |= Int((data[pos] >> UInt8(bit)) & 1) << i
                bit += 1
                if bit == 8 { bit = 0; pos += 1 }
            }
            return value
        }
        mutating func alignToByte() { if bit != 0 { bit = 0; pos += 1 } }
    }

    /// Canonical Huffman code: counts per length and symbols in code order.
    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        init(lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            for l in 1..<16 { offsets[l] = offsets[l - 1] + counts[l - 1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (s, l) in lengths.enumerated() where l != 0 { symbols[offsets[l]] = s; offsets[l] += 1 }
        }
        func decode(_ bits: inout Bits) throws -> Int {
            var code = 0, first = 0, index = 0
            for l in 1..<16 {
                code |= try bits.read(1)
                let count = counts[l]
                if code - count < first { return symbols[index + (code - first)] }
                index += count; first += count
                first <<= 1; code <<= 1
            }
            throw InflateError(description: "a bad code in the compressed data")
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    public static func inflate(_ data: [UInt8]) throws -> [UInt8] {
        var bits = Bits(data: data)
        var out: [UInt8] = []
        out.reserveCapacity(data.count * 4)
        var last = 0
        repeat {
            last = try bits.read(1)
            switch try bits.read(2) {
            case 0:
                bits.alignToByte()
                guard bits.pos + 4 <= data.count else { throw InflateError(description: "a stored block is cut short") }
                let len = Int(data[bits.pos]) | Int(data[bits.pos + 1]) << 8
                bits.pos += 4
                guard bits.pos + len <= data.count else { throw InflateError(description: "a stored block is cut short") }
                out.append(contentsOf: data[bits.pos..<bits.pos + len])
                bits.pos += len
            case 1:
                var lengths = [Int](repeating: 8, count: 288)
                for i in 144..<256 { lengths[i] = 9 }
                for i in 256..<280 { lengths[i] = 7 }
                try block(&bits, &out, Huffman(lengths: lengths), Huffman(lengths: [Int](repeating: 5, count: 30)))
            case 2:
                let hlit = try bits.read(5) + 257, hdist = try bits.read(5) + 1, hclen = try bits.read(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var codeLengths = [Int](repeating: 0, count: 19)
                for i in 0..<hclen { codeLengths[order[i]] = try bits.read(3) }
                let codeCode = Huffman(lengths: codeLengths)
                var lengths: [Int] = []
                while lengths.count < hlit + hdist {
                    let sym = try codeCode.decode(&bits)
                    switch sym {
                    case 0...15: lengths.append(sym)
                    case 16:
                        guard let previous = lengths.last else { throw InflateError(description: "a repeat with nothing before it") }
                        lengths += [Int](repeating: previous, count: 3 + (try bits.read(2)))
                    case 17: lengths += [Int](repeating: 0, count: 3 + (try bits.read(3)))
                    default: lengths += [Int](repeating: 0, count: 11 + (try bits.read(7)))
                    }
                }
                try block(&bits, &out, Huffman(lengths: Array(lengths[0..<hlit])), Huffman(lengths: Array(lengths[hlit..<hlit + hdist])))
            default:
                throw InflateError(description: "an unknown block type")
            }
        } while last == 0
        return out
    }

    private static func block(_ bits: inout Bits, _ out: inout [UInt8], _ lit: Huffman, _ dist: Huffman) throws {
        while true {
            let sym = try lit.decode(&bits)
            if sym < 256 { out.append(UInt8(sym)); continue }
            if sym == 256 { return }
            let li = sym - 257
            guard li < lengthBase.count else { throw InflateError(description: "a bad length code") }
            let length = lengthBase[li] + (try bits.read(lengthExtra[li]))
            let di = try dist.decode(&bits)
            guard di < distBase.count else { throw InflateError(description: "a bad distance code") }
            let distance = distBase[di] + (try bits.read(distExtra[di]))
            guard distance <= out.count else { throw InflateError(description: "a distance before the start") }
            let start = out.count - distance
            for i in 0..<length { out.append(out[start + i]) }
        }
    }
}
