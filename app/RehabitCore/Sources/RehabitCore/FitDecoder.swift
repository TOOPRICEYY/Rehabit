import Foundation

/// A minimal FIT file reader, the same as the Garmin bridge's `fit.py`. It
/// gives each global message number's records as [field number: value].
/// Invalid values are left out. Developer fields are skipped. Pure Swift.
public enum FitDecoder {
    public struct FitError: Error, CustomStringConvertible { public let description: String }

    public static let session = 18, record = 20, set = 225
    /// FIT timestamps count seconds from 1989-12-31T00:00:00Z.
    public static let epoch: TimeInterval = 631_065_600

    public typealias Message = [Int: Double]

    private struct Definition {
        let number: Int
        let bigEndian: Bool
        let fields: [(number: Int, size: Int, type: UInt8)]
        let developerBytes: Int
    }

    /// A raw FIT file, or the ZIP Garmin's download service wraps it in.
    public static func decode(_ blob: [UInt8]) throws -> [Int: [Message]] {
        let data = blob.count > 2 && blob[0] == 0x50 && blob[1] == 0x4B
            ? try ZipReader.file(endingWith: ".fit", in: blob) : blob
        guard data.count >= 12, Array(data[8..<12]) == Array(".FIT".utf8) else { throw FitError(description: "not a FIT file") }
        let header = Int(data[0])
        let size = Int(ZipReader.u32(data, 4))
        let end = min(data.count, header + size)
        var p = header
        var definitions: [Int: Definition] = [:]
        var out: [Int: [Message]] = [:]
        var lastTimestamp = 0
        func need(_ n: Int) throws { if p + n > data.count { throw FitError(description: "the FIT file is cut short") } }
        while p < end {
            try need(1)
            let h = Int(data[p]); p += 1
            if h & 0x80 != 0 {                                   // compressed-timestamp data message
                guard let d = definitions[(h >> 5) & 3] else { throw FitError(description: "a record with no definition") }
                let offset = h & 0x1F
                lastTimestamp = (lastTimestamp & ~0x1F) + offset + (offset < (lastTimestamp & 0x1F) ? 0x20 : 0)
                var rec = try read(data, &p, d)
                rec[253] = Double(lastTimestamp)
                out[d.number, default: []].append(rec)
            } else if h & 0x40 != 0 {                            // definition message
                try need(5)
                let big = data[p + 1] != 0
                let number = big ? Int(data[p + 2]) << 8 | Int(data[p + 3]) : Int(data[p + 3]) << 8 | Int(data[p + 2])
                let count = Int(data[p + 4]); p += 5
                try need(3 * count)
                var fields: [(Int, Int, UInt8)] = []
                for i in 0..<count { fields.append((Int(data[p + 3 * i]), Int(data[p + 3 * i + 1]), data[p + 3 * i + 2])) }
                p += 3 * count
                var developer = 0
                if h & 0x20 != 0 {
                    try need(1)
                    let n = Int(data[p]); p += 1
                    try need(3 * n)
                    for i in 0..<n { developer += Int(data[p + 3 * i + 1]) }
                    p += 3 * n
                }
                definitions[h & 0x0F] = Definition(number: number, bigEndian: big, fields: fields.map { ($0.0, $0.1, $0.2) },
                                                   developerBytes: developer)
            } else {                                             // normal data message
                guard let d = definitions[h & 0x0F] else { throw FitError(description: "a record with no definition") }
                let rec = try read(data, &p, d)
                if let ts = rec[253] { lastTimestamp = Int(ts) }
                out[d.number, default: []].append(rec)
            }
        }
        return out
    }

    private static func read(_ data: [UInt8], _ p: inout Int, _ d: Definition) throws -> Message {
        var rec: Message = [:]
        for field in d.fields {
            guard p + field.size <= data.count else { throw FitError(description: "the FIT file is cut short") }
            let raw = Array(data[p..<p + field.size])
            p += field.size
            if let value = scalar(raw, type: field.type, bigEndian: d.bigEndian) { rec[field.number] = value }
        }
        p += d.developerBytes
        return rec
    }

    /// The first value of a field when it is one number and valid; arrays,
    /// strings and invalid markers give nil.
    private static func scalar(_ raw: [UInt8], type: UInt8, bigEndian: Bool) -> Double? {
        func unsigned(_ bytes: [UInt8]) -> UInt64 {
            let ordered = bigEndian ? bytes : bytes.reversed()
            return ordered.reduce(0) { $0 << 8 | UInt64($1) }
        }
        let width: Int, invalid: UInt64?, signed: Bool
        switch type {
        case 0x00, 0x02: (width, invalid, signed) = (1, 0xFF, false)
        case 0x01: (width, invalid, signed) = (1, 0x7F, true)
        case 0x0A: (width, invalid, signed) = (1, 0x00, false)
        case 0x83: (width, invalid, signed) = (2, 0x7FFF, true)
        case 0x84: (width, invalid, signed) = (2, 0xFFFF, false)
        case 0x8B: (width, invalid, signed) = (2, 0x0000, false)
        case 0x85: (width, invalid, signed) = (4, 0x7FFF_FFFF, true)
        case 0x86: (width, invalid, signed) = (4, 0xFFFF_FFFF, false)
        case 0x8C: (width, invalid, signed) = (4, 0x0000_0000, false)
        case 0x8E: (width, invalid, signed) = (8, 0x7FFF_FFFF_FFFF_FFFF, true)
        case 0x8F: (width, invalid, signed) = (8, 0xFFFF_FFFF_FFFF_FFFF, false)
        case 0x90: (width, invalid, signed) = (8, 0, false)
        case 0x88:
            guard raw.count == 4 else { return nil }
            let f = Float(bitPattern: UInt32(truncatingIfNeeded: unsigned(raw)))
            return f.isFinite ? Double(f) : nil
        case 0x89:
            guard raw.count == 8 else { return nil }
            let f = Double(bitPattern: unsigned(raw))
            return f.isFinite ? f : nil
        default: return nil
        }
        guard raw.count == width else { return nil }       // arrays are not used
        let bits = unsigned(raw)
        if let invalid, bits == invalid { return nil }
        if signed {
            let shift = UInt64(64 - 8 * width)
            return Double(Int64(bitPattern: bits << shift) >> Int64(shift))
        }
        return Double(bits)
    }
}
