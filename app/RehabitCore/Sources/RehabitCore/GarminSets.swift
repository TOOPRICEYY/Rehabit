import Foundation

/// Garmin strength sets as the watch recorded them, from the activity's FIT
/// file. The FIT sets carry reps, weight (1/16 kg), start time and duration,
/// but no exercise name. Names come from the activity list's per-exercise
/// totals: consecutive runs of sets are matched to them by set count, reps and
/// heaviest weight, and the names are used only when exactly one ordering fits.
/// The same rules as the Garmin bridge's `fit_sets` and `label_sets`.
public enum GarminSets {
    /// One exercise's totals from `summarizedExerciseSets`.
    public struct Totals: Equatable, Sendable {
        public let name: String
        public let sets: Int
        public let reps: Int?
        /// Heaviest set in grams, when the exercise had a weight.
        public let maxWeightGrams: Double?
        public init(name: String, sets: Int, reps: Int?, maxWeightGrams: Double?) {
            self.name = name; self.sets = sets; self.reps = reps; self.maxWeightGrams = maxWeightGrams
        }
    }

    /// A working set read from the FIT file.
    public struct Recorded: Equatable, Sendable {
        public let reps: Int?
        public let weightKg: Double?
        public let start: Double?          // FIT seconds
        public let duration: Double
        public let restAfter: Double?
        public var averageHR: Double?
        public var peakHR: Double?
    }

    /// The working sets in a decoded FIT file, in order, with heart rate during each.
    public static func recorded(_ fit: [Int: [FitDecoder.Message]]) -> [Recorded] {
        let rows = (fit[FitDecoder.set] ?? []).enumerated()
            .sorted { (($0.element[6] ?? $0.element[254] ?? 0), $0.offset) < (($1.element[6] ?? $1.element[254] ?? 0), $1.offset) }
            .map(\.element)
        let heart = (fit[FitDecoder.record] ?? []).compactMap { r -> (Double, Double)? in
            guard let t = r[253], let bpm = r[3], bpm > 0 else { return nil }
            return (t, bpm)
        }.sorted { $0.0 < $1.0 }
        var out: [Recorded] = []
        for (i, r) in rows.enumerated() where r[5] == 1 {
            let duration = (r[0] ?? 0) / 1000
            let next = i + 1 < rows.count && rows[i + 1][5] == 0 ? rows[i + 1] : nil
            let rest = next.map { ($0[0] ?? 0) / 1000 }
            let weight = r[4].flatMap { $0 > 0 ? $0 / 16 : nil }
            var set = Recorded(reps: r[3].map { Int($0) }, weightKg: weight, start: r[6], duration: duration,
                               restAfter: rest.flatMap { $0 > 0 ? $0 : nil })
            if let start = r[6] {
                let during = heart.filter { $0.0 >= start && $0.0 < start + max(duration, 1) }.map(\.1)
                if !during.isEmpty {
                    set.averageHR = (during.reduce(0, +) / Double(during.count)).rounded()
                    set.peakHR = during.max()
                }
            }
            out.append(set)
        }
        return out
    }

    /// One name per working set, or nil unless exactly one ordering of the
    /// exercises fits the sets.
    public static func names(for sets: [Recorded], totals: [Totals]) -> [String]? {
        guard !totals.isEmpty, totals.reduce(0, { $0 + $1.sets }) == sets.count else { return nil }
        var found: [[String]] = []
        func fits(_ x: Totals, _ group: ArraySlice<Recorded>) -> Bool {
            if let reps = x.reps, group.reduce(0, { $0 + ($1.reps ?? 0) }) != reps { return false }
            if let heaviest = x.maxWeightGrams, heaviest > 0 {
                let grams = group.compactMap { $0.weightKg.map { $0 * 1000 } }
                guard let top = grams.max(), abs(top - heaviest) <= 500 else { return false }
            }
            return true
        }
        func walk(_ pos: Int, _ used: Set<Int>, _ names: [String]) {
            if found.count > 1 { return }
            if pos == sets.count { found.append(names); return }
            for (i, x) in totals.enumerated() where !used.contains(i) && x.sets > 0 && pos + x.sets <= sets.count {
                if fits(x, sets[pos..<pos + x.sets]) {
                    walk(pos + x.sets, used.union([i]), names + [String](repeating: x.name, count: x.sets))
                }
            }
        }
        walk(0, [], [])
        return found.count == 1 ? found[0] : nil
    }
}
