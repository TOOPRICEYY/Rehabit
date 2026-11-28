import XCTest
@testable import RehabitCore

/// What the tester on the round five design found in the core, each as a case. Made-up data only.
final class RoundFiveSimulatorFixTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 in Detroit

    func model() throws -> AppModel {
        AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
    }
    func entry(_ name: String, _ m: AppModel) throws -> CatalogueExercise {
        try XCTUnwrap(m.library.catalogue.first { $0.name == name }, name)
    }
    /// A finished session of the exercises given, three sets each, typed and not marked.
    @MainActor
    func typed(_ m: AppModel, _ title: String, _ names: [String]) throws {
        m.startWorkout(title: title)
        for name in names {
            for _ in 0..<3 { var set = try XCTUnwrap(m.addSet(try entry(name, m))); set.loadValue = 100; set.reps = 8; m.update(set) }
        }
        clock.addTimeInterval(1800)
        m.finishWorkout()
    }

    // MARK: Finishing without marking sets

    /// Someone who never marks a set done is asked only about rows laid out
    /// and left untouched, and the ones they keep are kept.
    @MainActor
    func testSomeoneWhoMarksNothingKeepsTheRowsTheySayToKeep() async throws {
        let m = try model()
        try typed(m, "Pull", ["Lat Pulldown (Cable)", "Biceps Curl (Dumbbell)"])
        m.save(m.routine(from: m.workouts[0]))
        clock.addTimeInterval(2 * 86_400)
        XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first)))
        XCTAssertEqual(m.activeSets.count, 6)
        XCTAssertEqual(m.unfinishedSets.count, 6)                           // all laid out, none touched yet
        func live() -> Int { let ids = Set(m.activeSets.map(\.id)); return m.ledgerHistory().filter { ids.contains($0.id) }.count }
        XCTAssertEqual(live(), 0, "rows only laid out were counted as load")
        // Heavier pulldowns typed in; the curls done as last time and left as they were.
        for var set in m.activeSets where set.exercise == "Lat Pulldown (Cable)" { set.loadValue = 110; m.update(set) }
        XCTAssertEqual(m.unfinishedSets.map(\.exercise), Array(repeating: "Biceps Curl (Dumbbell)", count: 3))
        XCTAssertEqual(live(), 3)   // what was typed counts now
        clock.addTimeInterval(1800)
        m.finishWorkout()                                                    // "Keep them"
        XCTAssertEqual(m.sets(of: try XCTUnwrap(m.workouts.first)).count, 6, "rows the person said to keep were thrown away")
    }

    @MainActor
    func testSomeoneWhoMarksNothingCanLeaveTheUntouchedRowsOut() async throws {
        let m = try model()
        try typed(m, "Pull", ["Lat Pulldown (Cable)", "Biceps Curl (Dumbbell)"])
        m.save(m.routine(from: m.workouts[0]))
        clock.addTimeInterval(2 * 86_400)
        XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first)))
        for var set in m.activeSets where set.exercise == "Lat Pulldown (Cable)" { set.loadValue = 110; m.update(set) }
        m.finishWorkout(removingUnfinished: true)                            // "Remove them"
        XCTAssertEqual(m.sets(of: try XCTUnwrap(m.workouts.first)).map(\.exercise), Array(repeating: "Lat Pulldown (Cable)", count: 3))
    }

    /// A session typed by hand with nothing marked has nothing to ask about.
    @MainActor
    func testRowsTypedAndNotMarkedAreNotAskedAbout() async throws {
        let m = try model()
        m.startWorkout()
        for _ in 0..<4 { var set = try XCTUnwrap(m.addSet(try entry("Dip", m))); set.reps = 8; m.update(set) }
        XCTAssertTrue(m.unfinishedSets.isEmpty)
        // Once one is marked, the rest are sets still to do.
        XCTAssertTrue(m.setDone(true, m.activeSets[0]))
        XCTAssertEqual(m.unfinishedSets.count, 3)
    }

    // MARK: A routine just done is not offered as not done

    @MainActor
    func testARoutineSavedFromASessionWasDoneThen() async throws {
        let m = try model()
        try typed(m, "Legs", ["Squat (Barbell)", "Leg Curl (Machine)"])
        let done = try XCTUnwrap(m.workouts.first)
        m.save(m.routine(from: done))
        XCTAssertEqual(m.routines.first?.lastUsed, done.end)
        XCTAssertNil(m.today().suggestion, "the routine made from today's session was offered as not done yet")
        clock.addTimeInterval(3 * 86_400)
        let later = try XCTUnwrap(m.today().suggestion)
        XCTAssertEqual(later.lastDone, done.startDay)
        XCTAssertFalse(later.reason.contains("Not done yet"), later.reason)
    }

    @MainActor
    func testASessionRepeatedOrBuiltByHandCountsForItsRoutine() async throws {
        let m = try model()
        try typed(m, "Legs", ["Squat (Barbell)", "Leg Curl (Machine)"])
        let first = try XCTUnwrap(m.workouts.first)
        m.save(m.routine(from: first))
        let routine = try XCTUnwrap(m.routines.first)
        // Three days on: the same session repeated, not begun from the routine.
        clock.addTimeInterval(3 * 86_400)
        XCTAssertTrue(m.startWorkout(repeating: first))
        for var set in m.activeSets { set.reps = 9; m.update(set) }
        clock.addTimeInterval(1800)
        m.finishWorkout()
        XCTAssertEqual(m.workouts.first?.routineID, routine.id)
        XCTAssertEqual(m.routines.first?.lastUsed, m.workouts.first?.end)
        XCTAssertNil(m.today().suggestion)
        // Other exercises, or the same in another order, are not a session of it.
        clock.addTimeInterval(86_400)
        try typed(m, "Other", ["Leg Curl (Machine)", "Squat (Barbell)"])
        XCTAssertNil(m.workouts.first?.routineID)
        XCTAssertEqual(m.today().suggestion?.routine.id, routine.id)
    }

    // MARK: A session with no sets and a limit on pain during sets

    @MainActor
    func testAGameIsNotHeldAgainstALimitOnPainDuringSets() async throws {
        let m = try model()
        var injury = Injury(label: "Left calf strain", side: .left, onset: Day("2026-10-01")!, tissues: ["calf"])
        injury.plan = InjuryPlan(rule: PainRule(duringMax: 4, settleHours: 24))
        m.save(injury)
        var summary = ActivitySummary(type: "pickleball", steps: 4000)
        summary.countsAs = "pickleball"
        let start = clock.addingTimeInterval(-3 * 3600)
        m.importWorkouts([ImportedWorkout(sourceID: "g1", title: "Pickleball", start: start, end: start.addingTimeInterval(3000),
                                          activity: summary)], source: "manual", inferSide: false)
        let check = try XCTUnwrap(m.ruleChecks(for: m.injuries[0]).first)
        XCTAssertNil(check.duringOutcome, "a game with no sets was marked not known against a limit on pain during sets")
        XCTAssertTrue(check.sentence.contains("No sets in this session"), check.sentence)
        XCTAssertEqual(check.settleOutcome, .unknown)                        // the time to settle still applies
    }
}
