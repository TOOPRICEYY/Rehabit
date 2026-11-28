import XCTest
@testable import RehabitCore

/// Round four: defects found by reading the code, each fixed with the test that shows it. Made-up data only.
final class RoundFourFixTests: XCTestCase {
    let detroit = TimeZone(identifier: "America/Detroit")!
    var now = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 in Detroit

    func model(_ store: Store? = nil, zone: TimeZone? = nil) throws -> AppModel {
        AppModel(store: try store ?? Store(path: ":memory:"), zone: zone ?? detroit, now: { self.now })
    }

    func steps(_ m: AppModel, days: Int, each: Double = 8000) {
        let today = Day(now, in: detroit)
        m.saveDailyMetrics((0..<days).map { DailyMetric(day: today.adding(-$0), metric: MetricName.steps, value: each, source: "phone") })
    }

    // MARK: A session keeps its day

    /// Logged at 23:30 in Detroit; its notes are edited later on a phone set to
    /// London time. The start did not change, so the day must not.
    @MainActor
    func testEditingNotesAfterAFlightDoesNotMoveTheSession() async throws {
        let store = try Store(path: ":memory:")
        let home = try model(store)
        let late = ISO8601DateFormatter().date(from: "2026-11-02T04:30:00Z")!      // 23:30 on Nov 1 in Detroit
        home.importWorkouts([ImportedWorkout(sourceID: "a", title: "Late session", start: late, end: late.addingTimeInterval(1800),
                                             sets: [ImportedSet(exercise: "Bench Press", reps: 8, loadValue: 100)])],
                            source: HevyCSV.source, inferSide: false)
        XCTAssertEqual(home.workouts.first?.startDay, Day("2026-11-01"))
        let away = try model(store, zone: TimeZone(identifier: "Europe/London")!)
        var edited = try XCTUnwrap(away.workouts.first)
        edited.notes = "felt fine"
        away.update(edited)
        XCTAssertEqual(away.workouts.first?.notes, "felt fine")
        XCTAssertEqual(away.workouts.first?.startDay, Day("2026-11-01"))
        XCTAssertEqual(away.sets(of: try XCTUnwrap(away.workouts.first)).map(\.workoutDay), [Day("2026-11-01")!])
        // Moving the start a day moves the day it was logged on by a day: Nov 1 where it was logged becomes Nov 2.
        edited = try XCTUnwrap(away.workouts.first)
        edited.start = edited.start.addingTimeInterval(86_400)
        edited.end = edited.start.addingTimeInterval(1800)
        away.update(edited)
        XCTAssertEqual(away.workouts.first?.startDay, Day("2026-11-02"))
    }

    // MARK: The usual week

    /// Steps began 14 days ago, the same every day. The ledger fills the four
    /// weeks before the first reading at the median, so the usual week is a
    /// full one. It was read as 3.5 times that, and the calf as 0.29 of usual.
    @MainActor
    func testTheFirstWeeksOfStepsAreAUsualWeek() async throws {
        let m = try model()
        steps(m, days: 15)
        XCTAssertTrue(m.hasUsualWeek)
        let calf = try XCTUnwrap(m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left })
        XCTAssertEqual(try XCTUnwrap(calf.ratio), 1, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(m.tissueDetail("calf", side: .left).ratio), 1, accuracy: 0.01)
    }

    /// Under a week of record before the week shown: the usual week is unknown,
    /// which is not a usual week of nothing. Nothing reads "usually 0" or "new".
    @MainActor
    func testAnUnknownUsualWeekIsNotZero() async throws {
        let m = try model()
        steps(m, days: 10)
        XCTAssertFalse(m.hasUsualWeek)
        let calf = try XCTUnwrap(m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left })
        XCTAssertGreaterThan(calf.week, 0)
        XCTAssertNil(calf.usualWeek); XCTAssertNil(calf.ratio); XCTAssertFalse(calf.isNew)
        XCTAssertNil(m.tissueDetail("calf", side: .left).usualWeek)
    }

    /// The list and the body map turn on the same day: with exactly a week of
    /// record before the week shown, both compare.
    @MainActor
    func testTheListAndTheMapAgreeOnTheFirstDayThereIsAUsualWeek() async throws {
        for days in 12...16 {
            let m = try model()
            steps(m, days: days)
            let calf = try XCTUnwrap(m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left })
            XCTAssertEqual(calf.usualWeek != nil, m.hasUsualWeek, "\(days) days of steps")
        }
    }

    /// Years of steps, a first set of curls three weeks ago and one this week.
    /// The biceps have two weeks of training record before this week, not four:
    /// their one earlier session is a weekly rate over 14 days. The calf, which
    /// only walks, keeps its full four weeks.
    @MainActor
    func testTrainingAndWalkingAreSpreadOverTheirOwnRecords() async throws {
        let m = try model()
        steps(m, days: 90)
        for daysAgo in [20, 2] {
            let at = now.addingTimeInterval(-Double(daysAgo) * 86_400)
            m.importWorkouts([ImportedWorkout(sourceID: "c\(daysAgo)", title: "Arms", start: at, end: at.addingTimeInterval(1200),
                                              sets: [ImportedSet(exercise: "Biceps Curl (Dumbbell)", reps: 10, loadValue: 20)])],
                             source: HevyCSV.source, inferSide: false)
        }
        let weeks = m.tissueWeeks()
        let biceps = try XCTUnwrap(weeks.first { $0.tissue.id == "biceps" && $0.side == .left })
        XCTAssertEqual(try XCTUnwrap(biceps.ratio), 2, accuracy: 0.01)       // one session this week, one in the two weeks before
        let calf = try XCTUnwrap(weeks.first { $0.tissue.id == "calf" && $0.side == .left })
        XCTAssertEqual(try XCTUnwrap(calf.ratio), 1, accuracy: 0.01)
    }

    // MARK: One game, two records

    func game(_ m: AppModel, id: String, source: String, start: Date, minutes: Double, steps: Double? = nil) {
        var summary = ActivitySummary(type: "pickleball", steps: steps)
        summary.countsAs = "pickleball"
        m.importWorkouts([ImportedWorkout(sourceID: id, title: "Pickleball", start: start, end: start.addingTimeInterval(minutes * 60),
                                          activity: summary)], source: source, inferSide: false)
    }

    func calf(_ m: AppModel) -> Double { m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left }?.week ?? 0 }

    @MainActor
    func testOneGameRecordedTwiceCountsOnceUntilThePersonSaysItWasTwo() async throws {
        let m = try model()
        let start = now.addingTimeInterval(-86_400)
        game(m, id: "typed", source: "manual", start: start.addingTimeInterval(300), minutes: 85)
        let typedOnly = calf(m)
        game(m, id: "9001", source: GarminSource.sourceName, start: start, minutes: 90, steps: 5000)
        let overlaps = m.activityOverlaps
        XCTAssertEqual(overlaps.count, 1)
        XCTAssertTrue(AppModel.isFromWatch(try XCTUnwrap(overlaps.first).counted), "the watch's record is the one counted")
        XCTAssertEqual(overlaps.first?.pattern, "pickleball")
        let once = calf(m)
        XCTAssertEqual(once, 5000 / 2 / 100 * 2, accuracy: 1e-9)         // the watch's steps alone
        XCTAssertNotEqual(once, typedOnly)
        m.keep(try XCTUnwrap(overlaps.first))                              // "these were two games"
        XCTAssertTrue(m.activityOverlaps.isEmpty)
        XCTAssertEqual(calf(m), once + typedOnly, accuracy: 1e-9)
    }

    @MainActor
    func testGamesBackToBackAndDifferentActivitiesAreNotOneSession() async throws {
        let m = try model()
        let start = now.addingTimeInterval(-86_400)
        game(m, id: "1", source: GarminSource.sourceName, start: start, minutes: 60, steps: 3000)
        game(m, id: "2", source: GarminSource.sourceName, start: start.addingTimeInterval(55 * 60), minutes: 60, steps: 3000)
        m.importWorkouts([ImportedWorkout(sourceID: "ride", title: "Ride", start: start, end: start.addingTimeInterval(3600),
                                          activity: ActivitySummary(type: "cycling"))], source: "manual", inferSide: false)
        XCTAssertTrue(m.activityOverlaps.isEmpty)
        XCTAssertEqual(calf(m), 2 * 3000 / 2 / 100 * 2 + 60 * 0.25 * 0.3, accuracy: 1e-6)
    }

    // MARK: A daily value that changed

    func testTheSameValueReadAgainIsNotNewer() throws {
        let store = try Store(path: ":memory:")
        let day = Day("2026-11-15")!
        let first = Date(timeIntervalSince1970: 1_795_000_000)
        try store.save([DailyMetric(day: day, metric: "hrv_ms", value: 60, source: "watch")], at: first)
        try store.save([DailyMetric(day: day, metric: "hrv_ms", value: 60, source: "watch")], at: first.addingTimeInterval(3600))
        XCTAssertEqual(try store.dailyMetrics().first?.updatedAt, first)
        try store.save([DailyMetric(day: day, metric: "hrv_ms", value: 62, source: "watch")], at: first.addingTimeInterval(7200))
        XCTAssertEqual(try store.dailyMetrics().first?.updatedAt, first.addingTimeInterval(7200))
    }

    /// A snapshot written before times were kept still reads, and a step count
    /// still only grows whichever copy is newer.
    func testOlderSnapshotsAndStepCountsMergeAsBefore() throws {
        let phone = try Store(path: ":memory:"), tablet = try Store(path: ":memory:")
        let day = Day("2026-11-15")!
        let early = Date(timeIntervalSince1970: 1_795_000_000)
        try phone.save([DailyMetric(day: day, metric: MetricName.steps, value: 9000, source: "phone")], at: early)
        try tablet.save([DailyMetric(day: day, metric: MetricName.steps, value: 4000, source: "phone")], at: early.addingTimeInterval(3600))
        try phone.merge(try tablet.snapshot())
        XCTAssertEqual(try phone.dailyMetrics().first?.value, 9000)
        let old = try JSONDecoder().decode(DailyMetric.self, from: Data(#"{"day":"2026-11-14","metric":"hrv_ms","value":55,"source":"watch"}"#.utf8))
        XCTAssertNil(old.updatedAt)
        XCTAssertEqual(old.value, 55)
    }
}
