import Foundation

/// The heart rate a watch recorded during a session, second by second, with the
/// sets it timed. Belongs to the watch's session, also after that is merged.
public struct HeartTrace: Record, Equatable {
    public static let kind = "heart"
    public var id: String
    public var workoutID: String
    public var workoutDay: Day
    /// The time of the first value.
    public var start: Date
    /// One byte a second in beats per minute, 0 where nothing was recorded.
    /// Empty when the watch's file was read and held no heart rate.
    public var bpm: Data
    /// The sets the watch timed, whether or not it could name them.
    public var sets: [TimedSet]
    public var updatedAt: Date
    public var parentID: String? { workoutID }
    public var day: Day? { workoutDay }

    /// One set as timed by the watch, `start` in seconds from the trace's start.
    public struct TimedSet: Codable, Equatable, Sendable {
        public var start: Double
        public var seconds: Double
        public var reps: Int?
        public var rest: Double?
        public var end: Double { start + seconds }
        public init(start: Double, seconds: Double, reps: Int? = nil, rest: Double? = nil) {
            self.start = start; self.seconds = seconds; self.reps = reps; self.rest = rest
        }
    }

    public static func id(for workoutID: String) -> String { workoutID + ":heart" }

    public init(workout: Workout, reading: HeartReading, updatedAt: Date) {
        id = HeartTrace.id(for: workout.id); workoutID = workout.id; workoutDay = workout.startDay
        start = reading.start ?? workout.start; bpm = reading.bpm; sets = reading.sets; self.updatedAt = updatedAt
    }

    /// The mean and the highest over a stretch of time, whole when no times are given.
    public func summary(from: Date? = nil, to: Date? = nil) -> (average: Double, peak: Double, seconds: Int)? {
        let values = Array(bpm)
        let first = from.map { Int(max(0, min(Double(values.count), $0.timeIntervalSince(start).rounded()))) } ?? 0
        let last = to.map { Int(max(0, min(Double(values.count), $0.timeIntervalSince(start).rounded()))) } ?? values.count
        guard first < last else { return nil }
        let inside = values[first..<last].filter { $0 > 0 }
        guard let peak = inside.max() else { return nil }
        return ((inside.reduce(0) { $0 + Double($1) } / Double(inside.count)).rounded(), Double(peak), inside.count)
    }

    /// The part between two times: a recording may run through more than one logged workout.
    func part(from: Date, to: Date) -> HeartTrace {
        let first = max(0, min(bpm.count, Int(from.timeIntervalSince(start).rounded(.down))))
        let last = max(first, min(bpm.count, Int(to.timeIntervalSince(start).rounded(.up))))
        var out = self
        out.start = start.addingTimeInterval(Double(first))
        out.bpm = Data(Array(bpm)[first..<last])
        out.sets = sets.compactMap { set in
            guard start.addingTimeInterval(set.start) >= from, start.addingTimeInterval(set.end) <= to else { return nil }
            var set = set
            set.start -= Double(first)
            return set
        }
        return out
    }

    public struct Point: Equatable, Sendable, Identifiable {
        public let time: Date
        public let bpm: Double
        /// Goes up where the recording had a break, so a line is not drawn across it.
        public let stretch: Int
        public var id: Date { time }
    }

    /// The trace for a chart, as means over equal steps, at most `most` of them.
    public func points(most: Int = 300) -> [Point] {
        let values = Array(bpm)
        guard !values.isEmpty, most > 0 else { return [] }
        let step = max(1, Int((Double(values.count) / Double(most)).rounded(.up)))
        var out: [Point] = [], stretch = 0, lastSecond = 0
        for from in Swift.stride(from: 0, to: values.count, by: step) {
            let inside = values[from..<min(from + step, values.count)].filter { $0 > 0 }
            guard !inside.isEmpty else { continue }
            if !out.isEmpty, from - lastSecond > max(30, step * 2) { stretch += 1 }
            lastSecond = from
            out.append(Point(time: start.addingTimeInterval(Double(from) + Double(step) / 2),
                             bpm: inside.reduce(0) { $0 + Double($1) } / Double(inside.count), stretch: stretch))
        }
        return out
    }
}

/// What a watch's file says about heart rate, before it belongs to a session here.
public struct HeartReading: Equatable, Sendable {
    /// The time of the first value. Nil when there is none.
    public var start: Date?
    public var bpm = Data()
    public var sets: [HeartTrace.TimedSet] = []

    public init(start: Date? = nil, bpm: Data = Data(), sets: [HeartTrace.TimedSet] = []) {
        self.start = start; self.bpm = bpm; self.sets = sets
    }

    /// Longer than this is a watch left running, or a wrong time in the file.
    static let mostSeconds = 12 * 3600.0

    init(fit: [Int: [FitDecoder.Message]]) {
        let samples = (fit[FitDecoder.record] ?? []).compactMap { r -> (time: Double, bpm: Double)? in
            guard let t = r[253], let bpm = ActivitySummary.heartRate(r[3]), bpm <= 255 else { return nil }
            return (t, bpm)
        }.sorted { $0.time < $1.time }
        let timed = GarminSets.recorded(fit)
        guard let zero = samples.first?.time ?? timed.compactMap(\.start).min() else { return }
        start = Date(timeIntervalSince1970: zero + FitDecoder.epoch)
        if let last = samples.last(where: { $0.time - zero <= HeartReading.mostSeconds }) {
            var values = [UInt8](repeating: 0, count: Int(last.time - zero) + 1)
            for s in samples where s.time <= last.time { values[Int(s.time - zero)] = UInt8(s.bpm) }
            bpm = Data(values)
        }
        sets = timed.compactMap { set in
            set.start.map { HeartTrace.TimedSet(start: $0 - zero, seconds: set.duration, reps: set.reps, rest: set.restAfter) }
        }
    }
}
