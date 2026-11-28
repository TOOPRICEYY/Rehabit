import XCTest
@testable import RehabitCore

/// Round five: defects in the code of the last three commits, each shown by a
/// test that fails for the reason in its message. Made-up data only.
final class RoundFiveCoreAttackTests: XCTestCase {
    let detroit = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 06:06 in Detroit

    func model(_ store: Store? = nil, zone: TimeZone? = nil) throws -> AppModel {
        AppModel(store: try store ?? Store(path: ":memory:"), zone: zone ?? detroit, now: { [unowned self] in self.clock })
    }
    func entry(_ name: String, _ m: AppModel) throws -> CatalogueExercise {
        try XCTUnwrap(m.library.catalogue.first { $0.name == name }, name)
    }
    func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// One finished session of one set, `daysAgo` days before the clock; the clock is put back after.
    @discardableResult
    func session(_ m: AppModel, daysAgo: Int, _ name: String, side: Side? = nil, load: Double, reps: Double) throws -> Workout {
        let saved = clock
        clock = clock.addingTimeInterval(-Double(daysAgo) * 86_400)
        m.startWorkout()
        var set = try XCTUnwrap(m.addSet(try entry(name, m), side: side))
        set.loadValue = load; set.loadUnit = .lb; set.reps = reps
        m.update(set)
        clock.addTimeInterval(1800)
        m.finishWorkout()
        clock = saved
        return try XCTUnwrap(m.workouts.first)
    }

    func game(_ m: AppModel, id: String, source: String, start: Date, minutes: Double, steps: Double? = nil, day: Day? = nil) {
        var summary = ActivitySummary(type: "pickleball", steps: steps)
        summary.countsAs = "pickleball"
        m.importWorkouts([ImportedWorkout(sourceID: id, title: "Pickleball", start: start, end: start.addingTimeInterval(minutes * 60),
                                          activity: summary, day: day)], source: source, inferSide: false)
    }
    func calfWeek(_ m: AppModel) -> Double { m.tissueWeeks().first { $0.tissue.id == "calf" && $0.side == .left }?.week ?? 0 }

    // MARK: 1. The week limits are not worked out again after an old session is edited

    @MainActor
    func testEditingASetOfAnOldSessionIsSeenByTheTissuesOwnWeekLimits() async throws {
        let m = try model()
        for (i, back) in stride(from: 130, through: 2, by: -2).enumerated() {
            try session(m, daysAgo: back, "Biceps Curl (Dumbbell)", load: 20, reps: 8 + Double((i * 7) % 9))
        }
        let key = "biceps|left"
        let before = try XCTUnwrap(m.cachedWeekLimits()[key], "enough history for own limits")
        // A slip found three weeks later: the set was 30 reps of the light curl, typed as 300.
        let today = Day(clock, in: detroit)
        let old = try XCTUnwrap(m.workouts.first { $0.startDay == today.adding(-20) })
        var set = try XCTUnwrap(m.sets(of: old).first)
        set.reps = 300
        m.update(set)
        let fresh = try XCTUnwrap(m.ownWeekLimits()[key])
        XCTAssertNotEqual(fresh.high, before.high, accuracy: 1e-9, "precondition: the edit moves the limit")
        let shown = try XCTUnwrap(m.cachedWeekLimits()[key])
        XCTAssertEqual(shown.high, fresh.high, accuracy: 1e-9,
                       "the Today screen still judges this week against limits from before the edit (cache keyed on revision, which update(set) does not bump)")
    }

    // MARK: 2. A daily value corrected after a copy with a later stamp arrived is put back

    func testABodyWeightCorrectedHereIsNotUndoneByTheCopyItCorrected() throws {
        let phone = try Store(path: ":memory:"), tablet = try Store(path: ":memory:")
        let day = Day("2026-11-15")!
        let real = Date(timeIntervalSince1970: 1_795_000_000)
        // The tablet's clock runs an hour fast; it stores 82 kg.
        try tablet.save([DailyMetric(day: day, metric: MetricName.bodyMass, value: 82, source: MetricName.manualSource)],
                        at: real.addingTimeInterval(3600))
        try phone.merge(try tablet.snapshot(at: real.addingTimeInterval(3600)))
        XCTAssertEqual(try phone.dailyMetrics(MetricName.bodyMass).first?.value, 82)
        // Ten minutes later the person sees 82 on the phone and corrects it to 80.
        try phone.save([DailyMetric(day: day, metric: MetricName.bodyMass, value: 80, source: MetricName.manualSource)],
                       at: real.addingTimeInterval(600))
        // The next sync brings the same, unchanged tablet copy.
        try phone.merge(try tablet.snapshot(at: real.addingTimeInterval(4000)))
        XCTAssertEqual(try phone.dailyMetrics(MetricName.bodyMass).first?.value, 80,
                       "the correction made after seeing 82 is undone by the very copy it corrected")
    }

    // MARK: 3. An activity on a later day than the phone's clock is left out of the week

    /// A game in Tokyo on Nov 19, then a flight to Honolulu, where it is still Nov 18.
    @MainActor
    func testAnActivityLoggedOnADayAheadOfTheClockStillCountsThisWeek() async throws {
        let honolulu = TimeZone(identifier: "Pacific/Honolulu")!
        clock = utc("2026-11-19T06:00:00Z")                               // Nov 18, 20:00 in Honolulu
        let m = try model(zone: honolulu)
        game(m, id: "77", source: GarminSource.sourceName, start: utc("2026-11-18T23:00:00Z"), minutes: 60,
             day: Day("2026-11-19"))                                       // 08:00 on Nov 19 on the watch's clock
        XCTAssertEqual(m.workouts.first?.startDay, Day("2026-11-19"))
        XCTAssertNotNil(m.activityLoad(for: try XCTUnwrap(m.workouts.first))?.tissue, "precondition: the game has load")
        XCTAssertGreaterThan(calfWeek(m), 0,
                             "loadToday moves the week's end to a later logged day only for sets, so the game's load is filtered out")
    }

    // MARK: 4. A pair kept as two can end with neither counted

    @MainActor
    func testAPairKeptAsTwoStillHasOneOfItsSessionsCountedWhenAThirdRecordArrives() async throws {
        let m = try model()
        let base = clock.addingTimeInterval(-86_400)
        game(m, id: "a", source: "manual", start: base, minutes: 60)
        game(m, id: "b", source: "manual", start: base.addingTimeInterval(60), minutes: 50)
        game(m, id: "c", source: GarminSource.sourceName, start: base.addingTimeInterval(120), minutes: 50, steps: 4000)
        let a = AppModel.importID(source: "manual", sourceID: "a"), b = AppModel.importID(source: "manual", sourceID: "b")
        let pair = try XCTUnwrap(m.activityOverlaps.first { $0.counted.id == a && $0.other.id == b }, "A is offered as counted over B")
        let beforeKeep = calfWeek(m)
        m.keep(pair)                                                       // "A and B were two games: both count"
        let others = Set(m.activityOverlaps.map(\.other.id))
        XCTAssertFalse(others.contains(a) && others.contains(b),
                       "after keeping A and B as two sessions, neither counts: \(m.activityOverlaps.map { ($0.counted.id, $0.other.id) })")
        XCTAssertGreaterThan(calfWeek(m), beforeKeep + 1e-9, "keeping two sessions added no load")
    }

    // MARK: 5. A routine started and abandoned is said to have been done

    @MainActor
    func testARoutineStartedAndNotDoneIsStillTheOneOffered() async throws {
        let m = try model()
        for (name, exercise) in [("Legs", "Leg Extension (Machine)"), ("Push", "Bench Press (Barbell)")] {
            m.save(Routine(name: name, items: [RoutineItem(exercise: exercise, pattern: try entry(exercise, m).pattern,
                                                           rounds: 1, targetCount: 10)]))
        }
        func doRoutine(_ name: String, daysAgo: Int) throws {
            let saved = clock
            clock = clock.addingTimeInterval(-Double(daysAgo) * 86_400)
            XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first { $0.name == name })))
            for set in m.activeSets { _ = m.setDone(true, set) }
            clock.addTimeInterval(1800)
            m.finishWorkout()
            clock = saved
        }
        try doRoutine("Legs", daysAgo: 10)
        try doRoutine("Push", daysAgo: 5)
        XCTAssertEqual(m.workouts.count, 2)
        XCTAssertEqual(m.today().suggestion?.routine.name, "Legs")
        // Started, nothing ticked, finished with the rows left out: the app logs nothing.
        XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first { $0.name == "Legs" })))
        clock.addTimeInterval(600)
        XCTAssertEqual(m.unfinishedSets.count, m.activeSets.count)          // every row is asked about
        m.finishWorkout(removingUnfinished: true)
        XCTAssertEqual(m.workouts.count, 2, "precondition: nothing was saved")
        let suggestion = m.today().suggestion
        XCTAssertEqual(suggestion?.routine.name, "Legs",
                       "Legs was not done, yet it is now 'done today' and Push is offered: \(suggestion?.reason ?? "nil")")
        XCTAssertEqual(suggestion?.lastDone, Day(clock, in: detroit).adding(-10))
    }

    // MARK: 6. An unknown usual week is drawn as a known one of nothing

    @MainActor
    func testTheBodyMapDoesNotDrawAnUnknownUsualWeekAsNew() async throws {
        let m = try model()
        let today = Day(clock, in: detroit)
        m.saveDailyMetrics((0..<30).map { DailyMetric(day: today.adding(-$0), metric: MetricName.steps, value: 8000, source: "phone") })
        try session(m, daysAgo: 0, "Biceps Curl (Dumbbell)", load: 20, reps: 10)    // the first set ever
        XCTAssertTrue(m.hasUsualWeek, "precondition: the map is shown, steps give it a usual week")
        let week = try XCTUnwrap(m.tissueWeek("biceps", side: .left, in: m.tissueWeeks()))
        XCTAssertNil(week.usualWeek, "precondition: the model knows the usual week is unknown")
        XCTAssertFalse(week.isNew)
        let level = HeatLevel(week, reading: .versusUsual, maxWeek: week.week)
        XCTAssertNotEqual(level, .new,
                          "HeatLevel draws an unknown usual week as .new, 'nothing in the four weeks before', which is a known zero")
    }

    // MARK: 7. Nudging the start of a session logged abroad moves it a day

    @MainActor
    func testMovingTheStartByMinutesKeepsTheDayItWasLoggedOn() async throws {
        let store = try Store(path: ":memory:")
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        clock = utc("2026-11-18T23:00:00Z")                                // 08:00 on Nov 19 in Tokyo
        let away = try model(store, zone: tokyo)
        try session(away, daysAgo: 0, "Biceps Curl (Dumbbell)", load: 20, reps: 10)
        XCTAssertEqual(away.workouts.first?.startDay, Day("2026-11-19"))
        clock = utc("2026-11-25T15:00:00Z")                                // home again
        let home = try model(store)
        var workout = try XCTUnwrap(home.workouts.first)
        workout.start = workout.start.addingTimeInterval(5 * 60)           // it began five minutes later than logged
        home.update(workout)
        XCTAssertEqual(home.workouts.first?.startDay, Day("2026-11-19"),
                       "a five-minute correction re-reads the day in the phone's present zone and moves the session to Nov 18")
    }

    // MARK: 8. A milestone's bar ignores the set that came closest

    @MainActor
    func testAMilestonesBarReadsTheSetNearestToIt() async throws {
        let m = try model()
        let today = Day(clock, in: detroit)
        var injury = Injury(label: "Calf", side: .left, onset: today.adding(-30), tissues: ["calf"])
        injury.plan = InjuryPlan(milestones: [Milestone(title: "Calf raise", exercise: "Single-Leg Calf Raise (Dumbbell)",
                                                        loadValue: 40, loadUnit: .lb, count: 20)])
        m.save(injury)
        try session(m, daysAgo: 5, "Single-Leg Calf Raise (Dumbbell)", side: .left, load: 40, reps: 18)   // 18 of 20 at the load
        try session(m, daysAgo: 2, "Single-Leg Calf Raise (Dumbbell)", side: .left, load: 100, reps: 1)   // one heavy rep
        let progress = try XCTUnwrap(m.milestones(for: try XCTUnwrap(m.injuries.first)).first)
        XCTAssertFalse(progress.isReached)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(progress.fraction), 0.9 - 1e-9,
                                    "the bar shows \(progress.current ?? -1) of \(progress.target ?? -1) \(progress.measure?.rawValue ?? "") after a set of 18 of 20 at the load")
    }
}
