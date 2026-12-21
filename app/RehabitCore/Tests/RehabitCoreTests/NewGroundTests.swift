import XCTest
@testable import RehabitCore

/// Steps in load as they are said while a set is entered, what a strain does to
/// them, and the pain kept beside them. Made-up data.
@MainActor
final class NewGroundTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)
    let press = "Single-Arm Bench Press (Dumbbell)"

    func model() throws -> AppModel {
        AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.clock })
    }

    func entry(_ name: String, _ m: AppModel) throws -> CatalogueExercise {
        try XCTUnwrap(m.library.catalogue.first { $0.name == name })
    }

    func day(_ back: Double) -> Date { Date(timeIntervalSince1970: 1_795_000_000 - back * 86_400) }

    @discardableResult
    func add(_ m: AppModel, _ name: String, _ load: Double, side: Side, pain: Double? = nil, done: Bool = true) throws -> WorkoutSet {
        var set = try XCTUnwrap(m.addSet(try entry(name, m), side: side))
        set.loadValue = load; set.loadUnit = .lb; set.reps = 8; set.pain = pain
        m.update(set)
        if done { m.setDone(true, set) }
        return try XCTUnwrap(m.activeSets.first { $0.id == set.id })
    }

    func session(_ m: AppModel, back: Double, _ name: String, _ loads: [Double], side: Side = .right) throws {
        clock = day(back)
        m.startWorkout()
        for load in loads { try add(m, name, load, side: side) }
        clock.addTimeInterval(1800); m.finishWorkout()
        clock = day(0)
    }

    func strain(back: Double, side: Side = .right) -> Injury {
        Injury(label: "Right pec strain", side: side, onset: Day(day(back), in: zone), tissues: ["pec_major"])
    }

    // MARK: The reference

    func testTheReferenceAndTheStepAreSaidForALegAtAnySize() async throws {
        let m = try model()
        try session(m, back: 10, "Leg Press (Machine)", [100, 118], side: .both)
        m.startWorkout()
        var set = try add(m, "Leg Press (Machine)", 120, side: .both, done: false)
        var line = try XCTUnwrap(m.loadSteps(for: m.block("Leg Press (Machine)")).first)
        let on = Day(day(10), in: zone).readable
        XCTAssertEqual(line.text, "28-day best: 118 lb, \(on). The heaviest set here is 2 lb above it (2%).")
        XCTAssertFalse(line.isStep)
        set.loadValue = 167; m.update(set)
        line = try XCTUnwrap(m.loadSteps(for: m.block("Leg Press (Machine)")).first)
        XCTAssertEqual(line.text, "28-day best: 118 lb, \(on). The heaviest set here is 49 lb above it (42%).")
        XCTAssertTrue(line.isStep)
        XCTAssertFalse(try XCTUnwrap(line.text).lowercased().contains("should"))
    }

    func testAfterAStrainTheLoadIsComparedWithWhatWasLiftedSince() async throws {
        let m = try model()
        try session(m, back: 16, press, [30]); try session(m, back: 10, press, [35])
        let hurt = strain(back: 10)
        m.save(hurt)
        m.startWorkout()
        try add(m, press, 15, side: .right, done: false)
        let onset = hurt.onset.readable
        XCTAssertEqual(m.loadSteps(for: m.block(press)).map(\.text), ["Right. First time since Right pec strain (\(onset))."])
        XCTAssertEqual(m.advice(for: m.block(press)).filter { $0.kind == .firstTime }.count, 1)
        m.discardWorkout()

        try session(m, back: 3, press, [15])
        m.startWorkout()
        try add(m, press, 20, side: .right, done: false)
        let line = try XCTUnwrap(m.loadSteps(for: m.block(press)).first)
        XCTAssertTrue(line.isStep, "20 lb is a step from the 15 lifted since, whatever was lifted before")
        XCTAssertEqual(line.text, "Right. Best since Right pec strain (\(onset)): 15 lb, \(Day(day(3), in: zone).readable). The heaviest set here is 5 lb above it (33%).")
        XCTAssertEqual(m.advice(for: m.block(press)).filter { $0.kind == .intensityJump }.map(\.detail),
                       ["Right, set 1: 33 percent above the heaviest since Right pec strain (\(onset))"])
        m.discardWorkout()
        // The other arm keeps its own 28 days.
        try session(m, back: 12, press, [35], side: .left)
        m.startWorkout()
        try add(m, press, 35, side: .left, done: false)
        XCTAssertEqual(m.loadSteps(for: m.block(press)).map(\.isStep), [false])
    }

    // MARK: Gaps

    func testAnEstimatedSessionEndsAGapAndItsLoadIsAFloor() async throws {
        let m = try model()
        try session(m, back: 26, "Seated Row (Cable)", [70], side: .both)
        let start = day(4)
        m.importWorkouts([ImportedWorkout(sourceID: "g", title: "Strength", start: start, end: start.addingTimeInterval(1800), sets: [
            ImportedSet(exercise: "Seated Row (Cable)", reps: 10, loadValue: 90, notes: "From Garmin totals: 1 sets, 10 reps, average weight.")])],
                         source: GarminSource.sourceName, inferSide: false)
        XCTAssertEqual(m.allSets.filter(\.isEstimate).count, 1)
        m.startWorkout()
        let set = try add(m, "Seated Row (Cable)", 70, side: .both, done: false)
        let kinds = m.advice(for: set).map(\.kind)
        XCTAssertFalse(kinds.contains(.layoff), "a layoff of 26 days, with a session 4 days ago")
        XCTAssertFalse(kinds.contains(.firstTime)); XCTAssertFalse(kinds.contains(.intensityJump))
        // An average of 90 means a set of at least 90, so 70 is not the best.
        XCTAssertTrue(try XCTUnwrap(m.loadSteps(for: m.block("Seated Row (Cable)")).first?.text).hasPrefix("28-day best: at least 90 lb"))
    }

    // MARK: Pain

    func testPainThatClimbsFromSetToSetIsStated() async throws {
        let m = try model()
        m.startWorkout()
        try add(m, press, 30, side: .right, pain: 2.5); try add(m, press, 30, side: .left, pain: 1)
        XCTAssertTrue(m.advice(for: m.block(press)).filter { $0.kind == .painClimb }.isEmpty)
        try add(m, press, 30, side: .right, pain: 3)
        XCTAssertTrue(m.advice(for: m.block(press)).filter { $0.kind == .painClimb }.isEmpty, "half a point is not a climb")
        try add(m, press, 35, side: .right, pain: 4); try add(m, press, 30, side: .left, pain: 1)
        XCTAssertEqual(m.advice(for: m.block(press)).filter { $0.kind == .painClimb }.map(\.detail),
                       ["Right, pain went from 2.5 on set 1 to 4 on set 3"])
    }

    func testPainPlacedInOneInjuryCountsForThatOneAlone() async throws {
        let m = try model()
        let pec = strain(back: 40)
        let triceps = Injury(label: "Right triceps", side: .right, onset: Day(day(60), in: zone), tissues: ["triceps"])
        m.save(pec); m.save(triceps)
        m.startWorkout()
        var set = try add(m, press, 20, side: .right, pain: 4)
        XCTAssertEqual(m.painSites(for: set).map(\.label), ["Right pec strain", "Right triceps"])   // the prime mover first
        XCTAssertEqual(m.setPain(in: [set], for: pec), 4); XCTAssertEqual(m.setPain(in: [set], for: triceps), 4)
        set.painInjuryID = triceps.id; m.update(set)
        XCTAssertNil(m.setPain(in: [set], for: pec)); XCTAssertEqual(m.setPain(in: [set], for: triceps), 4)
        set.painInjuryID = "an injury since deleted"
        XCTAssertEqual(m.setPain(in: [set], for: pec), 4)
    }

    func testExpectedPainIsSaidBeforeTheFirstSetAndKeptBesideTheMorning() async throws {
        let m = try model()
        let pec = strain(back: 40)
        m.save(pec)
        m.startWorkout()
        let set = try add(m, press, 20, side: .right, done: false)
        XCTAssertEqual(m.expectablePain.map(\.id), [pec.id])
        m.setExpectedPain(3.2, for: pec)
        XCTAssertEqual(m.active?.expectedPain, [pec.id: 3])
        m.setDone(true, set)
        XCTAssertTrue(m.expectablePain.isEmpty)
        m.setExpectedPain(5, for: pec)                                      // too late to be an expectation
        XCTAssertEqual(m.active?.expectedPain, [pec.id: 3])
        m.finishWorkout()
        let settling = try XCTUnwrap(m.settling(for: m.workouts[0]).first)
        XCTAssertEqual(settling.expected, 3)
        XCTAssertTrue(settling.readings.isEmpty, "an expectation was counted as a reading")
    }

    func testALevelLoggedNearTheMorningQuestionAnswersIt() async throws {
        let m = try model()
        let pec = strain(back: 40)
        m.save(pec)
        clock.addTimeInterval(10 * 3600)                                    // an afternoon
        m.startWorkout(); try add(m, press, 20, side: .right); m.finishWorkout()
        let morning = try XCTUnwrap(m.checks.first { $0.moment == .nextMorning })
        clock = morning.dueAt.addingTimeInterval(-50 * 60)                  // ten past seven, before it is asked
        m.logBaseline(injury: pec, pain: 2)
        XCTAssertEqual(m.checks.first { $0.id == morning.id }?.pain, 2)
        XCTAssertFalse(m.checks.contains { $0.moment == .baseline })
        clock = morning.dueAt.addingTimeInterval(13 * 3600)                 // that evening the question is closed
        m.logBaseline(injury: pec, pain: 3)
        XCTAssertEqual(m.checks.filter { $0.moment == .baseline }.map(\.pain), [3])
    }

    // MARK: One exercise under two names

    func testNamesOfOneExerciseShareAKeyAndOthersDoNot() async throws {
        // The same cases as the service's test_new_ground.py.
        let same = [("Dumbbell Bench Press", "Bench Press (Dumbbell)"), ("Barbell Biceps Curl", "Bicep Curl (Barbell)"),
                    ("Dumbbell Lateral Raise", "Lateral Raise (Dumbbell)"), ("Leg Press", "Leg Press (Machine)"),
                    ("Dumbbell Flye", "Chest Fly (Dumbbell)"), ("Pullups", "Pull-Up"), ("Seated Cable Row", "Seated Row (Cable)"),
                    ("Lat Pulldown", "lat pulldown (cable) "), ("One Arm Cable Lateral Raise", "Single-Arm Lateral Raise (Cable)"),
                    ("Slow Crunches", "Slow crunch"), ("Triceps Pushdown", "Triceps Pushdown (Cable)")]
        let apart = [("Bench Press", "Bench Press (Barbell)"), ("Curl", "Bicep Curl (Barbell)"), ("Pull Up", "Weighted Pull Up"),
                     ("Bicep Curl (Barbell)", "Close Grip Barbell Curl"), ("Bench Press (Dumbbell)", "Incline Bench Press (Dumbbell)"),
                     ("Bench Press (Dumbbell)", "Single-Arm Bench Press (Dumbbell)"), ("Row", "Barbell Row")]
        for (a, b) in same { XCTAssertEqual(ExerciseName.key(a), ExerciseName.key(b), "\(a), \(b)") }
        for (a, b) in apart { XCTAssertNotEqual(ExerciseName.key(a), ExerciseName.key(b), "\(a), \(b)") }
        let names = try model().library.catalogue.map(\.name)
        XCTAssertEqual(Set(names.map(ExerciseName.key)).count, names.count)
    }

    func testAnImportedNameCountsTowardsTheReference() async throws {
        let m = try model()
        try session(m, back: 5, "Bench Press (Dumbbell)", [30])
        for var set in m.allSets { set.exercise = "Dumbbell Bench Press"; m.update(set) }
        XCTAssertEqual(Set(m.allSets.map(\.exercise)), ["Dumbbell Bench Press"])
        m.startWorkout()
        try add(m, "Bench Press (Dumbbell)", 35, side: .right, done: false)
        let line = try XCTUnwrap(m.loadSteps(for: m.block("Bench Press (Dumbbell)")).first)
        XCTAssertTrue(line.isStep)
        XCTAssertTrue(try XCTUnwrap(line.text).contains("28-day best: 30 lb"), line.text ?? "")
    }

    // MARK: What the record cannot say

    func testAnAverageShowsALoadIsNotNewButIsNothingToStepFrom() async throws {
        let m = try model()
        let name = "Bench Press (Dumbbell)"
        try session(m, back: 15, name, [30])
        try session(m, back: 8, name, [35])
        for var set in m.allSets where set.loadValue == 35 { set.estimated = true; m.update(set) }
        m.startWorkout()
        var set = try add(m, name, 35, side: .right, done: false)
        var line = try XCTUnwrap(m.loadSteps(for: m.block(name)).first)
        let on = Day(day(8), in: zone).readable
        XCTAssertEqual(line.text, "Right. 28-day best: at least 35 lb, \(on) (the watch gave an average). The heaviest set here is the same.")
        XCTAssertFalse(line.isStep)
        XCTAssertFalse(m.advice(for: set).contains { $0.kind == .intensityJump })
        set.loadValue = 45; m.update(set)
        line = try XCTUnwrap(m.loadSteps(for: m.block(name)).first)
        XCTAssertFalse(line.isStep, "that day's heaviest set may have been heavier than its average")
    }

    func testADumbbellInEachHandCountsForOneArm() async throws {
        let m = try model()
        let name = "Bench Press (Dumbbell)"
        try session(m, back: 15, name, [30])
        try session(m, back: 8, name, [35], side: .both)
        m.startWorkout()
        try add(m, name, 35, side: .right, done: false)
        XCTAssertFalse(try XCTUnwrap(m.loadSteps(for: m.block(name)).first).isStep)
    }

    func testAGapInTheRecordIsSaidAsOne() async throws {
        let m = try model()
        let name = "Bench Press (Dumbbell)"
        try session(m, back: 900, name, [60])
        for back in stride(from: 90.0, through: 6, by: -7) { try session(m, back: back, "Leg Press (Machine)", [100], side: .both) }
        m.startWorkout()
        try add(m, name, 20, side: .right, done: false)
        XCTAssertEqual(try XCTUnwrap(m.loadSteps(for: m.block(name)).first).text,
                       "Right. First time on record since \(Day(day(900), in: zone).readable).")
    }
}
