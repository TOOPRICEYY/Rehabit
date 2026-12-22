#if DEBUG
import Foundation
import RehabitCore

/// A made-up workout in a throwaway in-memory database, for screenshots and
/// trying the workout screen. Debug builds only, and only when launched with
/// `-demo-workout`; the real database is not opened.
/// Made-up daily steps, about 8,000 a day, a little more at weekends.
struct DemoHealth: HealthSource {
    var name: String { "demo" }
    func requestAccess() async throws -> Bool { true }
    func dailyMetrics(from: Day, through: Day) async throws -> [DailyMetric] {
        var out: [DailyMetric] = [], day = from
        while day <= through {
            let steps = 7_000 + Double((day.number * 37) % 3_000) + (day.number % 7 >= 5 ? 2_500 : 0)
            out.append(DailyMetric(day: day, metric: MetricName.steps, value: steps, source: name))
            day = day.adding(1)
        }
        return out
    }
}

enum DemoData {
    /// Made-up injuries for the inbox walkthrough (`-demo-inbox`).
    static let inbox = Data("""
    {"schemaVersion":1,"exportedAt":"2026-11-17T12:00:00.000Z","injuries":[
    {"id":"demo-ham","label":"Right hamstring strain","side":"right","onset":"2026-09-02","onsetPrecision":"day","tissues":["hamstrings"],"mechanism":"Sprinting","notes":"Demo record.","updatedAt":"2026-11-17T12:00:00.000Z"},
    {"id":"demo-cuff","label":"Left rotator cuff irritation","side":"left","onset":"2026-06-01","onsetPrecision":"month","tissues":["rotator_cuff","side_delt"],"mechanism":"Overhead pressing","notes":"","updatedAt":"2026-11-17T12:00:00.000Z"},
    {"id":"demo-achilles","label":"Achilles tendon soreness","side":"both","onset":"2026-10-12","onsetPrecision":"week","tissues":["achilles"],"mechanism":"Hill running","notes":"","updatedAt":"2026-11-17T12:00:00.000Z"}]}
    """.utf8)

    static func modelIfRequested() -> AppModel? {
        if ProcessInfo.processInfo.arguments.contains("-demo-empty") {
            // With -demo-file the empty demo also keeps its data between launches.
            var path = ":memory:"
            if ProcessInfo.processInfo.arguments.contains("-demo-file") {
                path = FileManager.default.temporaryDirectory.appendingPathComponent("demo-empty.sqlite").path
                if ProcessInfo.processInfo.arguments.contains("-demo-reset") {
                    for suffix in ["", "-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: path + suffix) }
                }
            }
            guard let store = try? Store(path: path) else { return nil }
            return AppModel(store: store)
        }
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-demo-workout") else { return nil }
        // -demo-file keeps the demo in a file in the app's temporary folder, so
        // a walkthrough can relaunch and see its edits; -demo-reset starts it over.
        var path = ":memory:"
        if args.contains("-demo-file") {
            path = FileManager.default.temporaryDirectory.appendingPathComponent("demo.sqlite").path
            if args.contains("-demo-reset") {
                for suffix in ["", "-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: path + suffix) }
            }
        }
        guard let store = try? Store(path: path) else { return nil }
        if path != ":memory:", let existing = try? store.all(Workout.self), !existing.isEmpty {
            return AppModel(store: store)
        }
        // The clock starts four weeks back so the history has usual weeks; it
        // returns to the real time once the history is written.
        final class Clock { var offset: TimeInterval = 0 }
        let clock = Clock()
        let model = AppModel(store: store, now: { Date().addingTimeInterval(clock.offset) })
        model.profile = Profile(bodyweightKg: 78, unit: .lb)
        model.save(Injury(label: "Left quad strain", side: .left, onset: Day(Date().addingTimeInterval(-20 * 86_400)),
                          tissues: ["quads"]))
        if args.contains("-demo-steps") {
            model.save(Injury(label: "Right pec strain", side: .right, onset: Day(Date().addingTimeInterval(-15 * 86_400)),
                              tissues: ["pec_major"]))
        }
        func entry(_ name: String) -> CatalogueExercise { model.library.catalogue.first { $0.name == name }! }
        func fill(_ s: WorkoutSet, _ load: Double?, _ reps: Double?, pain: Double? = nil, warmup: Bool = false) {
            var s = model.activeSets.first { $0.id == s.id } ?? s
            s.loadValue = load; s.reps = reps; s.pain = pain; s.isWarmup = warmup
            model.update(s)
        }
        let squat = entry("Goblet Squat (Dumbbell)"), legExt = entry("Single-Leg Extension (Machine)")
        let row = entry("Single-Arm Row (Dumbbell)")
        let bench = entry("Bench Press (Dumbbell)"), rdl = entry("Romanian Deadlift (Barbell)")

        // Four earlier weeks, twice a week: squats, legs one side at a time,
        // rows heavier on the right, presses and hinges.
        for day in [27, 24, 20, 17, 13, 10, 6] {
            clock.offset = -Double(day) * 86_400
            model.startWorkout(title: "Earlier")
            for _ in 0..<3 { fill(model.addExercise(squat, mode: .together)[0], 35, 10) }
            for _ in 0..<2 {
                let pair = model.addExercise(legExt, mode: .perSide)
                fill(pair[0], 12.5, 10); fill(pair[1], 25, 10)
                let rows = model.addExercise(row, mode: .perSide)
                fill(rows[0], 25, 10); fill(rows[1], 35, 10)
            }
            for _ in 0..<3 { fill(model.addExercise(bench, mode: .together)[0], 30, 10) }
            if day % 2 == 0 { for _ in 0..<3 { fill(model.addExercise(rdl, mode: .together)[0], 95, 8) } }
            if args.contains("-demo-steps"), day <= 17 {
                // With -demo-steps: leg press, so today's set can step above its best.
                for _ in 0..<3 { fill(model.addExercise(entry("Leg Press (Machine)"), mode: .together)[0], 118, 8) }
            }
            model.finishWorkout(removingUnfinished: true)
        }
        // A workout brought in from Hevy, with no sides logged.
        clock.offset = -3 * 86_400
        let start = Date().addingTimeInterval(clock.offset)
        model.importWorkouts([ImportedWorkout(sourceID: "demo-push", title: "Push day", start: start,
                                              end: start.addingTimeInterval(45 * 60), sets: [
            ImportedSet(exercise: "Bench Press (Dumbbell)", reps: 10, loadValue: 30),
            ImportedSet(exercise: "Bench Press (Dumbbell)", reps: 8, loadValue: 35),
            ImportedSet(exercise: "Triceps Pushdown (Cable)", reps: 12, loadValue: 40),
        ])], source: HevyCSV.source)
        // This week: more squatting, fewer presses, and calf raises for the first time.
        clock.offset = -2 * 86_400
        model.startWorkout(title: "Lower A")
        for _ in 0..<5 { fill(model.addExercise(squat, mode: .together)[0], 40, 10) }
        for _ in 0..<3 { fill(model.addExercise(entry("Single-Leg Calf Raise (Dumbbell)"), mode: .perSide)[0], 20, 15) }
        fill(model.addExercise(bench, mode: .together)[0], 30, 8)
        model.finishWorkout(removingUnfinished: true)
        if args.contains("-demo-activity") {
            // With -demo-activity: a run from the watch four days ago, with no sets.
            let run = Date().addingTimeInterval(-4 * 86_400 - 2 * 3600)
            model.importWorkouts([ImportedWorkout(sourceID: "demo-run", title: "Morning Run", start: run,
                                                  end: run.addingTimeInterval(31 * 60 + 12),
                                                  activity: ActivitySummary(type: "running", distanceMeters: 5012,
                                                                            averageHeartRate: 148, maxHeartRate: 171,
                                                                            calories: 402, elevationGainMeters: 31, steps: 5120))],
                                 source: GarminSource.sourceName, inferSide: false)
            // Two gym "Cardio" sessions: Garmin does not say which machine.
            for (id, daysAgo) in [("demo-cardio-1", 5.0), ("demo-cardio-2", 6.0)] {
                let at = Date().addingTimeInterval(-daysAgo * 86_400)
                model.importWorkouts([ImportedWorkout(sourceID: id, title: "Cardio", start: at, end: at.addingTimeInterval(25 * 60),
                                                      activity: ActivitySummary(type: "indoor_cardio", averageHeartRate: 138,
                                                                                maxHeartRate: 172, calories: 260, steps: 60))],
                                     source: GarminSource.sourceName, inferSide: false)
            }
        }
        if args.contains("-demo-overlap") {
            // With -demo-overlap: yesterday's visit recorded twice, on the phone and
            // by a watch, so there is a merge to look over: one exercise in both, one with
            // the other leg's weight, and a heart rate for every second.
            clock.offset = -86_400
            model.startWorkout(title: "Leg day")
            func done(_ set: WorkoutSet, _ load: Double) {
                clock.offset += 180
                fill(set, load, 10)
                if let now = model.activeSets.first(where: { $0.id == set.id }) { model.setDone(true, now) }
            }
            for _ in 0..<3 { done(model.addExercise(legExt, mode: .leftOnly)[0], 15) }
            if args.contains("-demo-overlap-two") {
                // With -demo-overlap-two as well: the squats logged as a second workout
                // during the same recording.
                model.finishWorkout(removingUnfinished: true)
                clock.offset += 60
                model.startWorkout(title: "Squats")
            }
            for _ in 0..<2 { done(model.addExercise(squat, mode: .together)[0], 35) }
            clock.offset += 600
            model.finishWorkout(removingUnfinished: true)
            let watchStart = Date().addingTimeInterval(-86_400 - 60)
            // Right leg a minute after each left one, then the squats: up during a set, down after it.
            let timed = [280.0, 460, 640, 745, 925].map { HeartTrace.TimedSet(start: $0, seconds: 40, reps: 10, rest: 120) }
            let beats = (0..<1600).map { second -> UInt8 in
                let lift = timed.map { t -> Double in
                    let into = Double(second) - t.start
                    return into < 0 ? 0 : into < 50 ? into * 0.9 : 45 * exp(-(into - 50) / 60)
                }.max() ?? 0
                return UInt8(96 + lift + 3 * sin(Double(second) / 23))
            }
            var watched = ImportedWorkout(sourceID: "demo-watch", title: "Strength", start: watchStart,
                                          end: watchStart.addingTimeInterval(1600), sets: timed.enumerated().map { index, t in
                ImportedSet(exercise: index < 3 ? "Single-Leg Extension (Machine)" : "Goblet Squat (Dumbbell)", reps: 10,
                            loadValue: index < 3 ? 25 : 35, durationSeconds: t.seconds, averageHeartRate: 112 + 4 * Double(index),
                            peakHeartRate: 128 + 5 * Double(index), restAfterSeconds: t.rest)
            })
            watched.heart = HeartReading(start: watchStart, bpm: Data(beats), sets: timed)
            model.importWorkouts([watched], source: GarminSource.sourceName, inferSide: false)
        }
        clock.offset = 0
        // Steps for the last five weeks, so walking shows as leg load.
        Task { @MainActor in await model.importHealth(from: DemoHealth(), days: 40) }

        // Last session, so each side has its own history.
        model.startWorkout(title: "Lower A")
        for _ in 0..<2 {
            let pair = model.addExercise(legExt, mode: .perSide)
            fill(pair[0], 15, 10, pain: 2); fill(pair[1], 25, 10)
        }
        for _ in 0..<3 { fill(model.addExercise(squat, mode: .together)[0], 35, 10) }
        model.finishWorkout(removingUnfinished: true)
        // A routine to start from, made from that session.
        if let last = model.workouts.first { model.save(model.routine(from: last, name: "Lower B")) }

        // Today's session, part way through.
        model.startWorkout(title: "Lower B")
        fill(model.addExercise(squat, mode: .together)[0], 20, 10, warmup: true)
        fill(model.addExercise(squat, mode: .together)[0], 40, 8)
        let first = model.addExercise(legExt, mode: .perSide)
        fill(first[0], 15, 10, pain: 1.5); fill(first[1], 25, 10)
        let second = model.addRound(to: model.block(legExt.name))
        fill(second[0], 17.5, 10, pain: 3)
        var right = model.activeSets.first { $0.id == second[1].id }!
        right.range = .full; right.repsInReserve = 2
        model.update(right)
        let rows = model.addExercise(row, mode: .perSide)
        fill(rows[0], 30, 10)
        model.update(model.activeSets.first { $0.id == rows[0].id }!, partner: model.activeSets.first { $0.id == rows[1].id })
        var withNote = model.activeSets.first { $0.id == rows[0].id }!
        withNote.loadValue = 32.5
        model.update(withNote, partner: model.activeSets.first { $0.id == rows[1].id })
        if args.contains("-demo-steps") {
            // Today's leg press, 42 percent above the heaviest of the 28 days before.
            fill(model.addExercise(entry("Leg Press (Machine)"), mode: .together)[0], 167, 8)
        }
        return model
    }
}
#endif
