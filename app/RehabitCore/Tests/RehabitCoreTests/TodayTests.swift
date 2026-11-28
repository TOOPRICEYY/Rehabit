import XCTest
@testable import RehabitCore

/// The first screen's summary and the numbers behind the plan and session sheets. Made-up data only.
final class TodayTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 in Detroit

    func model(_ store: Store? = nil) throws -> AppModel {
        AppModel(store: try store ?? Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
    }
    func entry(_ name: String, _ m: AppModel) throws -> CatalogueExercise {
        try XCTUnwrap(m.library.catalogue.first { $0.name == name }, name)
    }
    @discardableResult
    func log(_ m: AppModel, _ name: String, load: Double, reps: Double, pain: Double? = nil, title: String = "Workout") throws -> Workout {
        m.startWorkout(title: title)
        var set = try XCTUnwrap(m.addSet(try entry(name, m)))
        set.loadValue = load; set.reps = reps; set.pain = pain
        m.update(set)
        clock.addTimeInterval(1800)
        m.finishWorkout()
        return try XCTUnwrap(m.workouts.first)
    }

    // MARK: A plan laid out is not a session done

    @MainActor
    func testARowLaidOutFromARoutineAndNeverTouchedIsNotLogged() async throws {
        let m = try model()
        m.startWorkout(title: "Pull")
        var a = try XCTUnwrap(m.addSet(try entry("Lat Pulldown (Cable)", m))); a.loadValue = 100; a.reps = 10; m.update(a)
        var b = try XCTUnwrap(m.addSet(try entry("Biceps Curl (Dumbbell)", m))); b.loadValue = 20; b.reps = 10; m.update(b)
        m.finishWorkout()
        m.save(m.routine(from: m.workouts[0]))
        clock.addTimeInterval(2 * 86_400)
        XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first)))
        let laidOut = m.activeSets
        XCTAssertGreaterThanOrEqual(laidOut.count, 2)
        let done = try XCTUnwrap(laidOut.first { $0.exercise == "Lat Pulldown (Cable)" })
        XCTAssertTrue(m.setDone(true, done))
        m.finishWorkout()                                     // without asking for the unfinished rows to go
        let kept = m.sets(of: try XCTUnwrap(m.workouts.first))
        XCTAssertEqual(kept.map(\.exercise), ["Lat Pulldown (Cable)"], "the curls were never touched and were logged as done")
        XCTAssertEqual(m.sets(named: "Biceps Curl (Dumbbell)").count, 1)
    }

    // MARK: Today

    @MainActor
    func testTodayOffersTheRoutineDoneLongestAgoAndNothingMidWorkout() async throws {
        let m = try model()
        XCTAssertNil(m.today().suggestion)
        for (name, exercise) in [("Push", "Bench Press (Barbell)"), ("Pull", "Lat Pulldown (Cable)"), ("Legs", "Leg Extension (Machine)")] {
            let item = RoutineItem(exercise: exercise, pattern: try entry(exercise, m).pattern)
            m.save(Routine(name: name, items: [item]))
        }
        XCTAssertEqual(m.today().suggestion?.routine.name, "Legs")           // none done yet: the first by name
        XCTAssertEqual(m.today().suggestion?.reason, "Not done yet")
        for name in ["Push", "Pull", "Legs"] {
            XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first { $0.name == name })))
            for set in m.activeSets { var s = set; s.loadValue = 50; s.reps = 8; m.update(s); _ = m.setDone(true, s) }
            XCTAssertNil(m.today().suggestion, "a session is in progress")
            XCTAssertTrue(m.today().workoutInProgress)
            m.finishWorkout()
            clock.addTimeInterval(2 * 86_400)
        }
        let summary = m.today()
        XCTAssertEqual(summary.suggestion?.routine.name, "Push")
        XCTAssertEqual(summary.suggestion?.reason, "Not done since Nov 18, 2026")
        XCTAssertEqual(summary.day, Day("2026-11-24"))
        XCTAssertTrue(summary.doneToday.isEmpty)
        XCTAssertEqual(summary.overlaps, 0); XCTAssertEqual(summary.unreadable, 0)
    }

    @MainActor
    func testAPlanAtAGlance() async throws {
        let m = try model()
        var knee = Injury(label: "Right knee", side: .right, onset: Day("2026-10-21")!, tissues: ["quads", "patellar_tendon"])
        XCTAssertNil(m.planGlance(for: knee))
        knee.plan = InjuryPlan(rule: PainRule(duringMax: 3, settleHours: 24), milestones: [
            Milestone(title: "Extension 40 x 10", exercise: "Leg Extension (Machine)", loadValue: 40, loadUnit: .lb, count: 10),
            Milestone(title: "Extension 80 x 10", exercise: "Leg Extension (Machine)", loadValue: 80, loadUnit: .lb, count: 10),
            Milestone(title: "Jog 10 minutes"),
        ], setBy: "Dana, physio", nextVisit: Day("2026-11-25"))
        m.save(knee)
        XCTAssertEqual(m.ruleShort(for: knee), ["Pain ≤ 3 during", "Settled in 24 h"])
        try log(m, "Leg Extension (Machine)", load: 60, reps: 8, pain: 4)
        let glance = try XCTUnwrap(m.today().plans.first)
        XCTAssertEqual(glance.limits, ["Pain ≤ 3 during", "Settled in 24 h"])
        XCTAssertEqual(glance.lastSession?.duringOutcome, .over)
        XCTAssertEqual(glance.lastSession?.settleOutcome, .unknown)
        XCTAssertEqual(glance.summary?.duringOver, 1); XCTAssertEqual(glance.summary?.duringWithin, 0)
        XCTAssertEqual(glance.summary?.settleUnknown, 1)
        XCTAssertEqual(glance.milestonesReached, 0); XCTAssertEqual(glance.milestones, 3)
        // The first milestone asks for 40 lb x 10: the load is met, the reps (8 of 10) are what is short.
        let next = try XCTUnwrap(glance.nextMilestone)
        XCTAssertEqual(next.milestone.title, "Extension 40 x 10")
        XCTAssertEqual(next.measure, .count); XCTAssertEqual(next.current, 8); XCTAssertEqual(next.target, 10)
        XCTAssertEqual(try XCTUnwrap(next.fraction), 0.8, accuracy: 1e-9)
        XCTAssertEqual(glance.daysToVisit, 7); XCTAssertEqual(glance.daysSinceOnset, 28)
        // Reached: full. The next one is then short on load, 60 of 80 lb.
        try log(m, "Leg Extension (Machine)", load: 60, reps: 10, pain: 2)
        let after = try XCTUnwrap(m.today().plans.first)
        XCTAssertEqual(after.milestonesReached, 1)
        XCTAssertEqual(after.nextMilestone?.measure, .load)
        XCTAssertEqual(after.nextMilestone?.current, 60); XCTAssertEqual(after.nextMilestone?.target, 80)
        XCTAssertEqual(m.milestones(for: after.injury).first?.fraction, 1)
        // A milestone ticked by hand has no number to show.
        XCTAssertNil(m.milestones(for: after.injury).last?.fraction)
        XCTAssertEqual(after.lastSession?.duringOutcome, .within)
    }

    /// A year of walking between 7,000 and 9,000 steps a day, then a week of
    /// 16,000. The calf's week is above anything its own weeks have been, and
    /// says so. The same year with an ordinary last week says nothing, and a
    /// fixed band of 0.7 to 1.3 is not what decides it.
    @MainActor
    func testATissueWeekIsJudgedAgainstItsOwnWeeks() async throws {
        func walked(lastWeek: Double?) throws -> AppModel {
            let m = try model()
            let today = Day(clock, in: zone)
            m.saveDailyMetrics((0..<400).map { back in
                let usual = 7000 + Double((back * 7919) % 2001)
                return DailyMetric(day: today.adding(-back), metric: MetricName.steps, value: back < 7 ? (lastWeek ?? usual) : usual, source: "phone")
            })
            return m
        }
        let ordinary = try walked(lastWeek: nil)
        XCTAssertTrue(ordinary.notableTissueWeeks().isEmpty)
        XCTAssertFalse(ordinary.ownWeekLimits().isEmpty)
        let big = try walked(lastWeek: 16_000)
        let notes = big.notableTissueWeeks()
        let calf = try XCTUnwrap(notes.first { $0.week.tissue.id == "calf" && $0.week.side == .left })
        XCTAssertEqual(calf.reading, .above); XCTAssertFalse(calf.isInjured)
        XCTAssertEqual(try XCTUnwrap(calf.week.ratio), 2, accuracy: 0.05)
        XCTAssertLessThan(try XCTUnwrap(calf.ownLimit), 1.3)
        // An injured tissue is always listed, first, whatever its week.
        ordinary.save(Injury(label: "Left calf", side: .left, onset: Day("2026-11-01")!, tissues: ["calf"]))
        let listed = ordinary.today().tissues
        XCTAssertEqual(listed.map(\.week.id), ["calf|left"])
        XCTAssertEqual(listed.first?.isInjured, true); XCTAssertNil(listed.first?.reading)
    }

    /// With under thirty earlier weeks to go by there is no range of its own:
    /// only a week of twice the usual is said, and as that, with no limit given.
    @MainActor
    func testAShortRecordSaysOnlyAWeekOfTwiceTheUsual() async throws {
        func walked(lastWeek: Double) throws -> AppModel {
            let m = try model()
            let today = Day(clock, in: zone)
            m.saveDailyMetrics((0..<60).map { DailyMetric(day: today.adding(-$0), metric: MetricName.steps, value: $0 < 7 ? lastWeek : 8000, source: "phone") })
            return m
        }
        let half = try walked(lastWeek: 12_000)                              // one and a half times: nothing is said
        XCTAssertTrue(half.ownWeekLimits().isEmpty)
        XCTAssertTrue(half.notableTissueWeeks().isEmpty)
        let double = try walked(lastWeek: 16_000)
        let calf = try XCTUnwrap(double.notableTissueWeeks().first { $0.week.tissue.id == "calf" && $0.week.side == .left })
        XCTAssertEqual(try XCTUnwrap(calf.week.ratio), 2, accuracy: 0.01)
        XCTAssertEqual(calf.reading, .above); XCTAssertNil(calf.ownLimit)
        let line = try XCTUnwrap(double.today().tissueLines.first { $0.notes.contains { $0.week.tissue.id == "calf" } })
        XCTAssertTrue(line.sentence.contains("too few weeks yet"), line.sentence)
        XCTAssertFalse(line.sentence.contains("own usual range"), line.sentence)
    }

    // MARK: The plan's session

    @MainActor
    func testAPlansSessionIsOfferedFirstWhileItIsBehind() async throws {
        let m = try model()
        for (name, exercise) in [("Push", "Bench Press (Barbell)"), ("Knee rehab", "Leg Extension (Machine)")] {
            m.save(Routine(name: name, items: [RoutineItem(exercise: exercise, pattern: try entry(exercise, m).pattern)]))
        }
        func run(_ name: String) throws {
            XCTAssertTrue(m.startWorkout(from: try XCTUnwrap(m.routines.first { $0.name == name })))
            for set in m.activeSets { var s = set; s.loadValue = 30; s.reps = 10; m.update(s); _ = m.setDone(true, s) }
            m.finishWorkout()
        }
        var knee = Injury(label: "Right knee", side: .right, onset: Day("2026-10-21")!, tissues: ["quads"])
        m.save(knee)
        knee = try XCTUnwrap(m.injuries.first)
        let rehab = try XCTUnwrap(m.routines.first { $0.name == "Knee rehab" })
        m.setPlanRoutine(rehab, timesAWeek: 2, for: knee)
        XCTAssertEqual(m.injuries.first?.plan?.routineID, rehab.id)
        XCTAssertEqual(m.injuries.first?.plan?.frequencyPerWeek, 2)
        var summary = m.today()
        XCTAssertEqual(summary.suggestion?.routine.name, "Knee rehab")
        XCTAssertEqual(summary.suggestion?.reason, "Plan for Right knee: 0 of 2 in the last 7 days")
        XCTAssertEqual(summary.plans.first?.sessionsText, "0 of 2 in the last 7 days")
        try run("Knee rehab")
        // Done today: not offered again today, though it is still one short.
        summary = m.today()
        XCTAssertEqual(summary.plans.first?.sessionsThisWeek, 1)
        XCTAssertEqual(summary.suggestion?.routine.name, "Push")
        clock.addTimeInterval(2 * 86_400)
        XCTAssertEqual(m.today().suggestion?.reason, "Plan for Right knee: 1 of 2 in the last 7 days")
        try run("Knee rehab")
        clock.addTimeInterval(86_400)
        // Twice in the last 7 days is what the plan says: the usual rule again.
        XCTAssertEqual(m.today().suggestion?.routine.name, "Push")
        XCTAssertEqual(m.today().plans.first?.sessionsText, "2 of 2 in the last 7 days")
        clock.addTimeInterval(6 * 86_400)
        XCTAssertEqual(m.today().plans.first?.sessionsThisWeek, 0, "sessions older than 7 days are not this week's")
        // A plan read from an older version, or with a number no week holds, reads without it.
        let old = try JSONDecoder().decode(InjuryPlan.self, from: Data(#"{"milestones":[],"setBy":"Dana","frequencyPerWeek":40}"#.utf8))
        XCTAssertNil(old.routineID); XCTAssertNil(old.frequencyPerWeek); XCTAssertEqual(old.setBy, "Dana")
        // A routine deleted later leaves the plan without a session, not with a broken one.
        m.deleteRoutine(id: rehab.id)
        XCTAssertNil(m.today().plans.first?.routine); XCTAssertNil(m.today().plans.first?.sessionsText)
        m.setPlanRoutine(nil, timesAWeek: nil, for: try XCTUnwrap(m.injuries.first))
        XCTAssertNil(m.injuries.first?.plan)
    }

    // MARK: Few lines

    /// One week of long days puts seven leg tissues, left and right, above
    /// their own usual range. That is one thing that happened, and reads as a
    /// line for each region, not fourteen.
    @MainActor
    func testOneBigWeekReadsAsALineForEachRegion() async throws {
        let m = try model()
        let today = Day(clock, in: zone)
        m.saveDailyMetrics((0..<400).map { back in
            DailyMetric(day: today.adding(-back), metric: MetricName.steps,
                        value: back < 7 ? 17_000 : 7000 + Double((back * 7919) % 2001), source: "phone")
        })
        m.save(Injury(label: "Left calf", side: .left, onset: Day("2026-11-01")!, tissues: ["calf"]))
        let summary = m.today()
        XCTAssertGreaterThanOrEqual(summary.tissues.count, 10)
        XCTAssertLessThanOrEqual(summary.tissueLines.count, 4)
        XCTAssertEqual(summary.tissueLines.flatMap(\.notes).count, summary.tissues.count, "every note is in exactly one line")
        let first = try XCTUnwrap(summary.tissueLines.first)
        XCTAssertTrue(first.isInjured)
        XCTAssertTrue(first.sentence.hasSuffix("(left): above its own usual range, 2.1× a usual week."), first.sentence)
        let lower = try XCTUnwrap(summary.tissueLines.first { !$0.isInjured && $0.notes.contains { $0.week.tissue.id == "achilles" } })
        XCTAssertTrue(lower.sentence.contains("(both sides): above their own usual range, 2.1× a usual week."), lower.sentence)
        for line in summary.tissueLines { XCTAssertFalse(line.sentence.lowercased().contains("should"), line.sentence) }
    }

    // MARK: A session at a glance

    @MainActor
    func testAWorkoutSummaryNamesTheTopSetAndTheRecordsSet() async throws {
        let m = try model()
        try log(m, "Bench Press (Barbell)", load: 135, reps: 8)
        clock.addTimeInterval(2 * 86_400)
        m.startWorkout(title: "Push")
        let bench = try entry("Bench Press (Barbell)", m)
        var warm = try XCTUnwrap(m.addSet(bench)); warm.loadValue = 95; warm.reps = 10; warm.isWarmup = true; m.update(warm)
        var one = try XCTUnwrap(m.addSet(bench)); one.loadValue = 145; one.reps = 6; one.pain = 2; m.update(one)
        var two = try XCTUnwrap(m.addSet(bench)); two.loadValue = 135; two.reps = 8; m.update(two)
        var curl = try XCTUnwrap(m.addSet(try entry("Biceps Curl (Dumbbell)", m))); curl.loadValue = 25; curl.reps = 12; m.update(curl)
        clock.addTimeInterval(2700)
        m.finishWorkout()
        m.setEffort(7, for: try XCTUnwrap(m.workouts.first))
        let summary = m.workoutSummary(try XCTUnwrap(m.workouts.first))
        XCTAssertEqual(summary.lines.map(\.exercise), ["Bench Press (Barbell)", "Biceps Curl (Dumbbell)"])
        let line = summary.lines[0]
        XCTAssertEqual(line.session.sets.count, 2)                       // the warm-up is not a working set
        XCTAssertEqual(line.session.topSet?.loadValue, 145)
        XCTAssertEqual(line.records, [.heaviestLoad, .bestE1RM, .mostRepsAtLoad].filter { $0 != .mostRepsAtLoad })
        XCTAssertTrue(summary.lines[1].records.isEmpty, "a first time at an exercise is not a record")
        XCTAssertEqual(summary.workingSets, 3); XCTAssertEqual(summary.records, 2)
        XCTAssertEqual(summary.maxPain, 2); XCTAssertEqual(try XCTUnwrap(summary.minutes), 45, accuracy: 0.01)
        let lb = WeightUnit.lb.kilograms
        XCTAssertEqual(summary.volumeKg, (145 * 6 + 135 * 8) * lb + 25 * 12 * 2 * lb, accuracy: 0.01)   // dumbbells are per hand
        // The calendar shows the day's hardest session.
        let day = try XCTUnwrap(m.calendar(from: Day(clock, in: zone), to: Day(clock, in: zone)).first)
        XCTAssertEqual(day.effort, 7)
    }
}
