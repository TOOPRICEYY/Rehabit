import XCTest
@testable import RehabitCore

/// What the simulator testers found in round five, each as a case. Made-up data only.
final class RoundFiveFixTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 in Detroit

    func model() throws -> AppModel {
        AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
    }
    func entry(_ name: String, _ m: AppModel) throws -> CatalogueExercise {
        try XCTUnwrap(m.library.catalogue.first { $0.name == name }, name)
    }
    func game(_ m: AppModel, id: String, start: Date, minutes: Double, steps: Double? = nil) {
        var summary = ActivitySummary(type: "pickleball", steps: steps)
        summary.countsAs = "pickleball"
        m.importWorkouts([ImportedWorkout(sourceID: id, title: "Pickleball", start: start, end: start.addingTimeInterval(minutes * 60),
                                          activity: summary)], source: "manual", inferSide: false)
    }

    // MARK: Rows

    @MainActor
    func testAWeightTypedWithTheRepsStillToComeIsKept() async throws {
        let m = try model()
        m.startWorkout()
        var first = try XCTUnwrap(m.addSet(try entry("Bench Press (Barbell)", m))); first.loadValue = 95; first.reps = 8; m.update(first)
        var second = try XCTUnwrap(m.addSet(try entry("Squat (Barbell)", m))); second.loadValue = 135; second.reps = nil; m.update(second)
        _ = try XCTUnwrap(m.addSet(try entry("Dip", m)))                          // added and left alone
        XCTAssertFalse(try XCTUnwrap(m.activeSets.first { $0.id == second.id }).isBlank)
        m.finishWorkout()                                                          // "keep them"
        let kept = m.sets(of: try XCTUnwrap(m.workouts.first))
        XCTAssertTrue(kept.contains { $0.exercise == "Squat (Barbell)" && $0.loadValue == 135 }, "a row with a weight typed was thrown away")
        XCTAssertFalse(kept.contains { $0.exercise == "Dip" })
    }

    @MainActor
    func testAnExerciseDoneBeforeComesWithLastTimesRounds() async throws {
        let m = try model()
        let bench = try entry("Bench Press (Barbell)", m)
        m.startWorkout()
        for (load, reps) in [(135.0, 8.0), (140, 6), (140, 5)] {
            var set = try XCTUnwrap(m.addSet(bench)); set.loadValue = load; set.reps = reps; m.update(set)
        }
        m.finishWorkout()
        clock.addTimeInterval(2 * 86_400)
        m.startWorkout()
        let laid = m.addExercise(bench, mode: .together)
        XCTAssertEqual(laid.map(\.loadValue), [135, 140, 140])
        XCTAssertEqual(laid.map(\.reps), [8, 6, 5])
        XCTAssertTrue(m.setDone(true, laid[0]))
        m.finishWorkout()                                                          // rounds two and three never touched
        XCTAssertEqual(m.sets(of: try XCTUnwrap(m.workouts.first)).count, 1, "rounds only laid out were logged as done")
        // An exercise never done starts with one row.
        m.startWorkout()
        XCTAssertEqual(m.addExercise(try entry("Dip", m), mode: .together).count, 1)
    }

    @MainActor
    func testASessionNeverNamedIsNamedForWhatWasDone() async throws {
        let m = try model()
        m.startWorkout()
        for name in ["Squat (Barbell)", "Bench Press (Barbell)", "Bench Press (Barbell)", "Dip", "Leg Curl (Machine)"] {
            var set = try XCTUnwrap(m.addSet(try entry(name, m))); set.loadValue = 50; set.reps = 5; m.update(set)
        }
        m.finishWorkout()
        XCTAssertEqual(m.workouts.first?.title, "Squat, Bench Press +2")
        clock.addTimeInterval(86_400)
        m.startWorkout(title: "Leg day")
        var set = try XCTUnwrap(m.addSet(try entry("Squat (Barbell)", m))); set.reps = 5; m.update(set)
        m.finishWorkout()
        XCTAssertEqual(m.workouts.first?.title, "Leg day")                        // a name given stands
    }

    // MARK: Search

    func testSearchFindsWhatWasMeant() throws {
        let library = Library.standard
        func first(_ text: String) -> String? { library.search(text).first?.name }
        XCTAssertEqual(first("chin"), "Chin-Up")                                  // not the names with "Machine" in them
        XCTAssertEqual(first("ohp"), "Overhead Press (Barbell)")
        XCTAssertEqual(first("rdl"), "Romanian Deadlift (Barbell)")
        XCTAssertEqual(first("db bench"), "Bench Press (Dumbbell)")
        XCTAssertEqual(first("pullup"), "Pull-Up")
        XCTAssertEqual(first("pull ups"), "Pull-Up")
        XCTAssertEqual(first("curls"), "Biceps Curl (Dumbbell)")
        XCTAssertEqual(first("single-leg extension"), "Single-Leg Extension (Machine)")
        XCTAssertTrue(library.search("zzz").isEmpty)
        XCTAssertEqual(library.search("").count, library.catalogue.count)
        XCTAssertTrue(library.search("chin").map(\.name).contains("Leg Press (Machine)"))   // still found, further down
    }

    @MainActor
    func testAmongEqualMatchesTheExerciseLoggedMostComesFirst() async throws {
        let m = try model()
        XCTAssertEqual(m.exerciseSearch("row").first?.name, "Upright Row (Cable)")           // the catalogue's order
        m.startWorkout()
        var set = try XCTUnwrap(m.addSet(try entry("Seated Row (Cable)", m))); set.loadValue = 100; set.reps = 10; m.update(set)
        m.finishWorkout()
        XCTAssertEqual(m.exerciseSearch("row").first?.name, "Seated Row (Cable)")
        XCTAssertEqual(m.exerciseSearch("").count, m.library.catalogue.count)
    }

    // MARK: Activities and injuries

    @MainActor
    func testAGameThatLoadsAnInjuryIsASessionForIt() async throws {
        let m = try model()
        let today = Day(clock, in: zone)
        m.save(Injury(label: "Left calf", side: .left, onset: today.adding(-20), tissues: ["calf"]))
        let injury = try XCTUnwrap(m.injuries.first)
        game(m, id: "g1", start: clock.addingTimeInterval(-3600), minutes: 50, steps: 3000)   // ended ten minutes ago
        // Asked about like a session finished here.
        let asked = m.checks.filter { $0.injuryID == injury.id && $0.workoutID == m.workouts.first?.id }
        XCTAssertTrue(asked.contains { $0.moment == .afterSession }, "no question after a game that loaded the injury")
        // Its day is a day the injury was trained, and the report counts and names it.
        XCTAssertEqual(m.timeline(for: injury, days: 7).last?.trained, true)
        let report = m.report(for: injury, days: 28)
        XCTAssertEqual(report.sessionsLoading, 1)
        XCTAssertEqual(report.activities, [InjuryActivityLine(activity: "Pickleball", sessions: 1, minutes: 50)])
        XCTAssertTrue(m.reportText(for: injury, days: 28).contains("- Pickleball: 1 session, 50 minutes in all."))
        // A game long over is not asked about now.
        game(m, id: "g0", start: clock.addingTimeInterval(-5 * 86_400), minutes: 50, steps: 3000)
        let old = try XCTUnwrap(m.workouts.first { $0.startDay == today.adding(-5) })
        XCTAssertFalse(m.checks.contains { $0.workoutID == old.id })
        // A ride does not load the calf enough to be its session.
        XCTAssertEqual(m.report(for: injury, days: 28).sessionsLoading, 2)
    }

    // MARK: Steps an activity cannot have had

    func testAStepCountTheActivityCannotHaveHadIsNotCountedFrom() {
        let ledger = Ledger(library: .standard)
        let byLength = ledger.activityReps(pattern: "pickleball", minutes: 25, intensity: 1)
        XCTAssertGreaterThan(byLength, 5)
        // 60 steps in 25 minutes is a watch that was not counting: the length is used.
        XCTAssertEqual(ledger.activityReps(pattern: "pickleball", minutes: 25, intensity: 1, steps: 60), byLength, accuracy: 1e-9)
        // 9,000 steps in 12 minutes is 750 a minute: counted as the most a person takes.
        XCTAssertEqual(ledger.activityReps(pattern: "pickleball", minutes: 12, intensity: 1, steps: 9000),
                       ledger.activityReps(pattern: "pickleball", minutes: 12, intensity: 1, steps: 220 * 12), accuracy: 1e-9)
        XCTAssertEqual(ledger.countedSteps(4000, minutes: 90), 4000)
        XCTAssertEqual(ledger.countedSteps(4000, minutes: nil), 4000)
        XCTAssertNil(ledger.countedSteps(0, minutes: 30))
    }
}
