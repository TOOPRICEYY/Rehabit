import Foundation

/// One tissue and side over a week, in detail: for the body map's sheet.
public struct TissueDetail: Equatable, Sendable {
    public struct Contribution: Equatable, Sendable {
        public let exercise: String
        /// Effective reps this exercise put on the tissue in the week.
        public let dose: Double
    }
    public let tissue: String
    public let side: Side
    public let weekEnding: Day
    /// Dose in each of the five weeks up to `weekEnding`, oldest first. The
    /// last is the week itself; the four before it make the usual week.
    public let weekly: [Double]
    public let contributions: [Contribution]
    /// The four weeks before as a weekly rate over the days there is a record
    /// for. Nil when there is under a week of record: unknown, not zero.
    public let usualWeek: Double?

    public var week: Double { weekly.last ?? 0 }
    public var ratio: Double? { usualWeek.flatMap { $0 > 0 ? week / $0 : nil } }
}

/// The two ways the body map can be coloured.
public enum HeatReading: String, CaseIterable, Sendable {
    /// This week's dose, from faint to strong, against the most-loaded tissue.
    case thisWeek
    /// This week against the usual week, on a scale centred on 1×.
    case versusUsual
}

/// What colour a region gets. No load is never shown as the lowest colour,
/// and a tissue with nothing to compare against is never an extreme one.
public enum HeatLevel: Equatable, Sendable {
    /// No load this week: an empty outline.
    case empty
    /// Loaded this week with nothing in the four weeks before: no ratio.
    case new
    /// Loaded this week, with too short a record to say what its usual week
    /// is. Not the same as `new`, which says the four weeks before were empty.
    case unknown
    /// This week: 0 (just above nothing) to 1 (the most-loaded tissue).
    /// Versus usual: -1 (half a usual week or less) through 0 (usual) to 1 (double or more).
    case value(Double)

    public init(_ week: TissueWeek?, reading: HeatReading, maxWeek: Double) {
        guard let week, week.week > 0 else { self = .empty; return }
        switch reading {
        case .thisWeek:
            self = .value(maxWeek > 0 ? min(1, week.week / maxWeek) : 1)
        case .versusUsual:
            guard let usual = week.usualWeek else { self = .unknown; return }
            guard usual > 0, let ratio = week.ratio else { self = .new; return }
            self = .value(HeatLevel.position(ofRatio: ratio))
        }
    }

    /// Where a ratio sits on the versus-usual scale: the base-2 logarithm,
    /// clamped, so 0.5× is -1, 1× is 0 and 2× or more is 1.
    public static func position(ofRatio ratio: Double) -> Double {
        guard ratio > 0, ratio.isFinite else { return ratio > 0 ? 1 : -1 }
        return min(1, max(-1, log2(ratio)))
    }
}

/// Which way a figure faces.
public enum BodyView: String, CaseIterable, Sendable {
    /// Facing the viewer: the person's left is on the viewer's right.
    case front
    /// Seen from behind: the person's left is on the viewer's left.
    case back

    /// The side of the body drawn on the viewer's left (`true`) or right half.
    public func side(onViewerLeft: Bool) -> Side {
        switch self {
        case .front: return onViewerLeft ? .right : .left
        case .back: return onViewerLeft ? .left : .right
        }
    }

    /// Which half of the figure a side of the body is drawn on.
    public func isOnViewerLeft(_ side: Side) -> Bool { self.side(onViewerLeft: true) == side }
}

/// A point in figure units (the figure is `BodyMap.size`).
public struct BodyPoint: Equatable, Sendable {
    public let x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// A drawn outline in figure units: straight lines and cubic curves, as plain
/// values, so the drawing is the same on every platform and can be tested here.
public struct BodyPath: Equatable, Sendable {
    public enum Element: Equatable, Sendable {
        case move(BodyPoint)
        case line(BodyPoint)
        case curve(to: BodyPoint, control1: BodyPoint, control2: BodyPoint)
        case close
    }
    public let elements: [Element]
    public init(_ elements: [Element]) { self.elements = elements }

    /// Reads SVG path data: M, L, H, V, C, Q and Z, absolute or relative, with
    /// repeated arguments. Quadratic curves become cubic ones. Nil for
    /// anything else, or for a path that does not start with a move.
    public init?(svg: String) {
        var elements: [Element] = []
        var numbers: [Double] = []
        var command: Character?
        var token = ""
        var current = BodyPoint(0, 0), start = BodyPoint(0, 0)
        var failed = false

        func flushToken() {
            guard !token.isEmpty else { return }
            if let value = Double(token) { numbers.append(value) } else { failed = true }
            token = ""
        }
        func flushCommand() {
            flushToken()
            guard let command else { if !numbers.isEmpty { failed = true }; return }
            let relative = command.isLowercase
            let count: Int
            switch command.lowercased() {
            case "m", "l": count = 2
            case "h", "v": count = 1
            case "c": count = 6
            case "q": count = 4
            case "z": count = 0
            default: failed = true; return
            }
            if count == 0 {
                if !numbers.isEmpty || elements.isEmpty { failed = true; return }
                elements.append(.close); current = start
                return
            }
            guard !numbers.isEmpty, numbers.count % count == 0 else { failed = true; return }
            if elements.isEmpty && command.lowercased() != "m" { failed = true; return }
            func point(_ i: Int) -> BodyPoint {
                BodyPoint(numbers[i] + (relative ? current.x : 0), numbers[i + 1] + (relative ? current.y : 0))
            }
            var i = 0
            while i < numbers.count {
                switch command.lowercased() {
                case "m":
                    let p = point(i)
                    // Pairs after the first are lines, as SVG has it.
                    if i == 0 { elements.append(.move(p)); start = p } else { elements.append(.line(p)) }
                    current = p
                case "l":
                    current = point(i); elements.append(.line(current))
                case "h":
                    current = BodyPoint(numbers[i] + (relative ? current.x : 0), current.y); elements.append(.line(current))
                case "v":
                    current = BodyPoint(current.x, numbers[i] + (relative ? current.y : 0)); elements.append(.line(current))
                case "c":
                    let c1 = point(i), c2 = point(i + 2), p = point(i + 4)
                    elements.append(.curve(to: p, control1: c1, control2: c2)); current = p
                default:
                    let q = point(i), p = point(i + 2)
                    let c1 = BodyPoint(current.x + (q.x - current.x) * 2 / 3, current.y + (q.y - current.y) * 2 / 3)
                    let c2 = BodyPoint(p.x + (q.x - p.x) * 2 / 3, p.y + (q.y - p.y) * 2 / 3)
                    elements.append(.curve(to: p, control1: c1, control2: c2)); current = p
                }
                i += count
            }
            numbers = []
        }

        for character in svg {
            if character.isLetter && character != "e" && character != "E" {
                flushCommand()
                numbers = []
                command = character
            } else if character == "," || character.isWhitespace {
                flushToken()
            } else if character == "-" || character == "+" {
                // A sign starts a new number unless it is an exponent's.
                if let last = token.last, last != "e", last != "E" { flushToken() }
                token.append(character)
            } else if character == "." {
                if token.contains(".") && !token.contains("e") && !token.contains("E") { flushToken() }
                token.append(character)
            } else if character.isNumber || character == "e" || character == "E" {
                token.append(character)
            } else {
                return nil
            }
            if failed { return nil }
        }
        flushCommand()
        if failed || elements.isEmpty { return nil }
        self.elements = elements
    }

    private func mapPoints(_ f: (BodyPoint) -> BodyPoint) -> BodyPath {
        BodyPath(elements.map { element in
            switch element {
            case .move(let p): return .move(f(p))
            case .line(let p): return .line(f(p))
            case .curve(let p, let c1, let c2): return .curve(to: f(p), control1: f(c1), control2: f(c2))
            case .close: return .close
            }
        })
    }

    /// The same path on the other half of the figure.
    public var mirrored: BodyPath { mapPoints { BodyPoint(BodyMap.size.width - $0.x, $0.y) } }

    /// An open path of one piece, drawn from its end back to its start. Nil otherwise.
    public var reversed: BodyPath? {
        guard case .move(let first)? = elements.first else { return nil }
        var points = [first]
        var out: [Element] = []
        for element in elements.dropFirst() {
            switch element {
            case .line(let p): points.append(p)
            case .curve(let p, _, _): points.append(p)
            case .move, .close: return nil
            }
        }
        out.append(.move(points[points.count - 1]))
        for (i, element) in elements.enumerated().dropFirst().reversed() {
            switch element {
            case .curve(_, let c1, let c2): out.append(.curve(to: points[i - 1], control1: c2, control2: c1))
            default: out.append(.line(points[i - 1]))
            }
        }
        return BodyPath(out)
    }

    /// This open path, then `other` carried on from where this one ends (its
    /// own first move becomes a line), closed.
    public func closed(with other: BodyPath) -> BodyPath {
        var out = elements
        for element in other.elements {
            if case .move(let p) = element { out.append(.line(p)) } else { out.append(element) }
        }
        out.append(.close)
        return BodyPath(out)
    }

    /// Each piece as a run of points, curves cut into `steps` straight lines.
    public func polygons(steps: Int = 12) -> [[BodyPoint]] {
        var out: [[BodyPoint]] = []
        var run: [BodyPoint] = []
        for element in elements {
            switch element {
            case .move(let p):
                if run.count > 1 { out.append(run) }
                run = [p]
            case .line(let p):
                run.append(p)
            case .curve(let p, let c1, let c2):
                guard let from = run.last else { continue }
                for step in 1...max(1, steps) {
                    let t = Double(step) / Double(max(1, steps)), m = 1 - t
                    let a = m * m * m, b = 3 * m * m * t, c = 3 * m * t * t, d = t * t * t
                    run.append(BodyPoint(a * from.x + b * c1.x + c * c2.x + d * p.x, a * from.y + b * c1.y + c * c2.y + d * p.y))
                }
            case .close:
                break
            }
        }
        if run.count > 1 { out.append(run) }
        return out
    }

    /// The box around the path, curves included.
    public var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let points = polygons(steps: 24).flatMap { $0 }
        guard let first = points.first else { return (0, 0, 0, 0) }
        var box = (minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
        for p in points {
            box.minX = min(box.minX, p.x); box.maxX = max(box.maxX, p.x)
            box.minY = min(box.minY, p.y); box.maxY = max(box.maxY, p.y)
        }
        return box
    }

    /// The area enclosed, every piece taken as closed.
    public var area: Double {
        polygons(steps: 24).reduce(0) { total, polygon in
            var sum = 0.0
            for i in polygon.indices {
                let p = polygon[i], q = polygon[(i + 1) % polygon.count]
                sum += p.x * q.y - q.x * p.y
            }
            return total + abs(sum) / 2
        }
    }

    /// Whether a point is inside, every piece taken as closed.
    public func contains(_ point: BodyPoint) -> Bool {
        var inside = false
        for polygon in polygons() {
            var j = polygon.count - 1
            for i in polygon.indices {
                let a = polygon[i], b = polygon[j]
                if (a.y > point.y) != (b.y > point.y),
                   point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
                j = i
            }
        }
        return inside
    }
}

/// One tissue on one figure, drawn for the viewer's left half; `mirrored`
/// paths are the other half.
public struct BodyRegion: Equatable, Sendable {
    public let tissue: String
    public let view: BodyView
    /// The filled shape.
    public let outline: BodyPath
    /// Lines inside the shape that show its parts (the rows of the abs, the
    /// heads of the quads). Drawing only: the tissue is one region.
    public let creases: [BodyPath]
    /// What a tap lands on: the outline, or for a tendon a larger shape around it.
    public let hit: BodyPath
    /// Tendons are slim bands with a distinct outline.
    public let isTendon: Bool
}

/// A line or mark that only finishes the drawing (kneecap, shin, collarbone):
/// no tissue and no load behind it.
public struct BodyDetail: Equatable, Sendable {
    public let view: BodyView
    public let path: BodyPath
    /// Filled shapes are closed; the rest are drawn as lines.
    public let isFilled: Bool
}

/// The figures: one smooth silhouette and a drawn shape per tissue, defined
/// once for the viewer's left half and mirrored, so the sides are exact. The
/// drawing itself is in `BodyFigureData`, made by a script from hand-placed points.
public enum BodyMap {
    public static let size = (width: 200.0, height: 460.0)

    /// The viewer's left half of the outline, from the top of the head to the
    /// crotch, both on the centre line.
    public static let silhouetteHalf = BodyPath(svg: BodyFigureData.silhouetteHalf) ?? BodyPath([])

    /// The whole body as one closed outline, shared by both views.
    public static let silhouette: BodyPath = {
        guard let back = silhouetteHalf.mirrored.reversed else { return silhouetteHalf }
        return silhouetteHalf.closed(with: back)
    }()

    /// Every tissue's shape, for the viewer's left half. Within a view the
    /// tendons come last, so drawn in this order their larger tap targets sit on top.
    public static let regions: [BodyRegion] = {
        let all = BodyFigureData.regions.map { raw -> BodyRegion in
            let outline = BodyPath(svg: raw.outline) ?? BodyPath([])
            return BodyRegion(tissue: raw.tissue, view: raw.view, outline: outline,
                              creases: raw.creases.compactMap { BodyPath(svg: $0) },
                              hit: raw.hit.flatMap { BodyPath(svg: $0) } ?? outline, isTendon: raw.tendon)
        }
        return BodyView.allCases.flatMap { view in
            all.filter { $0.view == view && !$0.isTendon } + all.filter { $0.view == view && $0.isTendon }
        }
    }()

    public static let details: [BodyDetail] = BodyFigureData.details.compactMap { raw in
        BodyPath(svg: raw.path).map { BodyDetail(view: raw.view, path: $0, isFilled: raw.filled) }
    }

    public static func regions(_ view: BodyView) -> [BodyRegion] { regions.filter { $0.view == view } }
    public static func details(_ view: BodyView) -> [BodyDetail] { details.filter { $0.view == view } }

    /// The region a tap at `point` lands on, and which half of the figure it
    /// is on: the topmost in drawing order, as the screen has it.
    public static func region(at point: BodyPoint, in view: BodyView) -> (region: BodyRegion, onViewerLeft: Bool)? {
        let onViewerLeft = point.x <= size.width / 2
        let folded = onViewerLeft ? point : BodyPoint(size.width - point.x, point.y)
        return regions(view).last { $0.hit.contains(folded) }.map { ($0, onViewerLeft) }
    }
}

extension AppModel {
    /// False until there is a week of sets or of steps before the week shown:
    /// before that there is no usual week to compare with, and "new" on every
    /// tissue would say nothing. The same test `tissueWeeks` applies.
    public var hasUsualWeek: Bool {
        _ = tick
        let days = priorDays(before: Day(now(), in: zone))
        return days.training >= 7 || days.walking >= 7
    }

    /// The week for one tissue on one side. The ledger files a set done with
    /// both sides under each side, so a "both" entry only appears in data from
    /// elsewhere; when it does, it counts for either side.
    public func tissueWeek(_ tissue: String, side: Side, in weeks: [TissueWeek]) -> TissueWeek? {
        weeks.first { $0.tissue.id == tissue && $0.side == side }
            ?? weeks.first { $0.tissue.id == tissue && $0.side == .both }
    }
}
