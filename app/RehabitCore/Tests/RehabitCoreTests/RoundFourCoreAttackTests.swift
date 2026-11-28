import XCTest
@testable import RehabitCore

/// Round four: attacks on step weighting, activity load and their merge paths.
/// Made-up data only.
final class RoundFourCoreAttackTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var now = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18

    // MARK: StepWeighting

    /// Minute samples for `days` days, steps and heart rate side by side.
    func minuteSamples(days: Int, from start: Date) -> (steps: [IntervalSample], heart: [IntervalSample]) {
        var steps: [IntervalSample] = [], heart: [IntervalSample] = []
        let count = days * 24 * 60
        steps.reserveCapacity(count); heart.reserveCapacity(count)
        for i in 0..<count {
            let t = start.addingTimeInterval(Double(i) * 60)
            steps.append(IntervalSample(start: t, end: t.addingTimeInterval(60), value: Double(40 + i % 80)))
            heart.append(IntervalSample(start: t, end: t.addingTimeInterval(60), value: Double(70 + i % 60)))
        }
        return (steps, heart)
    }

    /// 90 days of minute samples (about 130,000 step samples and as many heart
    /// rates) must be weighted in a few seconds. The heart-rate lookup scans
    /// from the first reading for every step sample, so the time grows with the
    /// square of the input: measured once, 90 days took 23.5 s in a release
    /// build (about 10 minutes in debug). A 90-day run is too slow to keep as a
    /// test, so this checks the growth: four times the days should take about
    /// four times as long, not sixteen.
    func testStepWeightingTimeGrowsLinearlyWithTheSamples() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var resting: [Day: Double] = [:]
        for d in 0..<40 { resting[Day(start, in: zone).adding(d - 5)] = 58 }
        func time(days: Int) -> TimeInterval {
            let s = minuteSamples(days: days, from: start)
            let began = Date()
            let weights = StepWeighting.dayWeights(steps: s.steps, heartRate: s.heart, excluded: [], restingHR: resting, zone: zone)
            let took = Date().timeIntervalSince(began)
            XCTAssertGreaterThanOrEqual(weights.count, days)
            return took
        }
        _ = time(days: 1)                                   // warm up
        let small = time(days: 4), large = time(days: 16)
        XCTAssertLessThan(large / small, 8,
                          "4 days took \(small) s and 16 days \(large) s: \(large / small) times as long for 4 times the samples")
    }

    // MARK: Snapshot merge of daily values

    /// A body weight typed wrong and corrected is put back to the wrong value
    /// by the next merge with a device that still holds the first entry:
    /// the merge keeps the larger of two daily values, which suits a step count
    /// read twice in a day but not a value the person corrected.
    @MainActor
    func testACorrectedBodyWeightSurvivesAMerge() async throws {
        let phone = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        let today = Day(now, in: zone)
        phone.logBodyweight(95, on: today)                 // a slip for 59
        let tablet = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        _ = tablet.merge(try XCTUnwrap(phone.exportJSON()))
        now.addTimeInterval(60)
        phone.logBodyweight(59, on: today)                 // corrected
        XCTAssertEqual(phone.bodyweightKg(on: today), 59)
        _ = phone.merge(try XCTUnwrap(tablet.exportJSON()))   // the tablet changed nothing
        XCTAssertEqual(phone.bodyweightKg(on: today), 59, "the correction was undone by a merge")
    }

    /// The heart-rate weighting of a day's steps is worked out again when heart
    /// rate syncs late, and only for the last two days. A merge with a device
    /// still holding the earlier, larger weight puts it back, and once the day
    /// is more than two days old it is never worked out again: the day's
    /// walking load stays inflated.
    @MainActor
    func testARecomputedStepWeightIsNotRevertedByAMerge() async throws {
        let phone = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        let today = Day(now, in: zone)
        let day = today.adding(-1)
        var metrics: [DailyMetric] = []
        for i in 0..<10 { metrics.append(DailyMetric(day: today.adding(-i), metric: MetricName.steps, value: 8000, source: "phone")) }
        phone.saveDailyMetrics(metrics)
        phone.saveDailyMetrics([DailyMetric(day: day, metric: MetricName.stepHRWeight, value: 2.5, source: "apple_health")])
        let tablet = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        _ = tablet.merge(try XCTUnwrap(phone.exportJSON()))
        now.addTimeInterval(3600)
        // Heart rate arrives late; the day is worked out again and is ordinary.
        phone.saveDailyMetrics([DailyMetric(day: day, metric: MetricName.stepHRWeight, value: 1.0, source: "apple_health")])
        func achilles() -> Double {
            phone.tissueDays(last: 7).days.first { $0.tissue == "achilles" && $0.side == .left && $0.day == day }?.dose ?? 0
        }
        let corrected = achilles()
        _ = phone.merge(try XCTUnwrap(tablet.exportJSON()))
        let weight = phone.dailyMetrics(MetricName.stepHRWeight).first { $0.day == day }?.value
        XCTAssertEqual(weight, 1.0, "the recomputed weight was replaced by the older one")
        XCTAssertEqual(achilles(), corrected, accuracy: 1e-9, "walking load changed by a merge that brought nothing new")
    }

    // MARK: Activities in the weekly comparison

    /// Eight weeks of the same ride every third day, and nothing else: the week
    /// is an ordinary one, but the usual week reads 0 (and the ratio unknown),
    /// because the first recorded day looks only at sets and steps.
    @MainActor
    func testRidesAloneGiveAUsualWeek() async throws {
        let m = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        var rides: [ImportedWorkout] = []
        for i in stride(from: 1, through: 56, by: 3) {
            let at = now.addingTimeInterval(-Double(i) * 86_400)
            rides.append(ImportedWorkout(sourceID: "ride\(i)", title: "Ride", start: at, end: at.addingTimeInterval(3600),
                                         activity: ActivitySummary(type: "road_biking")))
        }
        m.importWorkouts(rides, source: GarminSource.sourceName, inferSide: false)
        let quads = try XCTUnwrap(m.tissueWeeks().first { $0.tissue.id == "quads" && $0.side == .left })
        XCTAssertGreaterThan(quads.week, 0)
        XCTAssertGreaterThan(try XCTUnwrap(quads.usualWeek), 0, "eight weeks of rides, yet no usual week to compare with")
        XCTAssertEqual(quads.ratio ?? 0, 1, accuracy: 0.35)
    }

    /// The same rides, with a first bench press 20 days ago: the 28 days of
    /// rides before the week are divided as if only 14 days had history, so the
    /// usual week of the quads is doubled and an ordinary week reads as half.
    @MainActor
    func testRidesBeforeTheFirstSetAreNotScaledUp() async throws {
        let m = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        var items: [ImportedWorkout] = []
        for i in stride(from: 1, through: 56, by: 3) {
            let at = now.addingTimeInterval(-Double(i) * 86_400)
            items.append(ImportedWorkout(sourceID: "ride\(i)", title: "Ride", start: at, end: at.addingTimeInterval(3600),
                                         activity: ActivitySummary(type: "road_biking")))
        }
        m.importWorkouts(items, source: GarminSource.sourceName, inferSide: false)
        let without = try XCTUnwrap(m.tissueWeeks().first { $0.tissue.id == "quads" && $0.side == .left })
        let bench = now.addingTimeInterval(-20 * 86_400 + 7200)
        m.importWorkouts([ImportedWorkout(sourceID: "bench", title: "Push", start: bench, end: bench.addingTimeInterval(1800),
                                          sets: [ImportedSet(exercise: "Bench Press", reps: 8, loadValue: 135)])],
                         source: HevyCSV.source, inferSide: false)
        let with = try XCTUnwrap(m.tissueWeeks().first { $0.tissue.id == "quads" && $0.side == .left })
        XCTAssertEqual(with.week, without.week, accuracy: 1e-9)       // the press does not touch the quads
        // The four weeks before this one, as the detail view shows them: their mean is the usual week.
        let detail = m.tissueDetail("quads", side: .left)
        let fourWeeks = detail.weekly[0..<4].reduce(0, +)
        XCTAssertGreaterThan(fourWeeks, 0)
        XCTAssertEqual(try XCTUnwrap(with.usualWeek), fourWeeks / 4, accuracy: 1e-6,
                       "usual week \(String(describing: with.usualWeek)), but the four weeks before held \(fourWeeks) (\(fourWeeks / 4) a week)")
    }

    // MARK: Deleting an activity

    /// A run from the watch (with an effort and a note given here) deleted by
    /// mistake cannot be restored: only a workout with sets is kept in the
    /// trash. And the tombstone stops the watch's copy from coming back on the
    /// next read, so the session and its load are gone for good.
    @MainActor
    func testADeletedRunCanBeRestored() async throws {
        let m = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        let start = now.addingTimeInterval(-86_400)
        func read() -> ImportSummary {
            m.importWorkouts([ImportedWorkout(sourceID: "7001", title: "Morning Run", start: start, end: start.addingTimeInterval(3000),
                                              activity: ActivitySummary(type: "running", averageHeartRate: 150, steps: 8000))],
                             source: GarminSource.sourceName, inferSide: false)
        }
        _ = read()
        var run = try XCTUnwrap(m.workouts.first)
        run.effort = 7; run.notes = "hill repeats"
        m.update(run)
        run = try XCTUnwrap(m.workouts.first)
        m.deleteWorkout(run)
        XCTAssertEqual(read().activitiesAdded, 0)                     // a deletion is not undone by the watch
        XCTAssertEqual(m.recentlyDeleted.map(\.id), [run.id], "the deleted run is not in Recently deleted")
        XCTAssertTrue(m.restoreWorkout(id: run.id), "the deleted run cannot be restored")
        XCTAssertEqual(m.workouts.first?.notes, "hill repeats")
    }

    // MARK: The same session twice

    /// A pickleball game the watch recorded and the person also logged by hand
    /// ("Log an activity") is counted twice, and nothing offers it for review,
    /// though a session a watch and the phone both recorded should be shown as
    /// a proposal (README, "Data").
    @MainActor
    func testAGameLoggedByHandAndByTheWatchIsOfferedForReview() async throws {
        let m = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.now })
        let start = now.addingTimeInterval(-86_400)
        m.importWorkouts([ImportedWorkout(sourceID: "9001", title: "Pickleball", start: start, end: start.addingTimeInterval(5400),
                                          activity: ActivitySummary(type: "pickleball", averageHeartRate: 125, steps: 5000))],
                         source: GarminSource.sourceName, inferSide: false)
        let watchOnly = m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left }?.week ?? 0
        var typed = ActivitySummary(type: "pickleball", averageHeartRate: 125, steps: 5000)
        typed.countsAs = "pickleball"
        m.importWorkouts([ImportedWorkout(sourceID: "typed-1", title: "Pickleball", start: start.addingTimeInterval(120),
                                          end: start.addingTimeInterval(5400), activity: typed)],
                         source: "manual", inferSide: false)
        let both = m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left }?.week ?? 0
        XCTAssertEqual(m.workouts.count, 2)
        XCTAssertTrue(both <= watchOnly + 1e-9 || !m.sessionOverlaps.isEmpty,
                      "calf load went from \(watchOnly) to \(both) and no overlap was offered for review")
    }
}
