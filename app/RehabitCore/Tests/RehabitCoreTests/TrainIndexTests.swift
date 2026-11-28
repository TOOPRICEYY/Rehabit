import XCTest
@testable import RehabitCore

/// The Train tab's per-workout tallies and exercise list, each built in one pass,
/// against what `sets(of:)` per workout gives.
final class TrainIndexTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date()

    func noon(_ day: String) -> Date { Day(day)!.start(in: zone).addingTimeInterval(12 * 3600) }

    func makeModel() throws -> AppModel {
        let model = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
        model.profile = Profile(bodyweightKg: 80, unit: .kg)
        return model
    }

    @discardableResult
    func log(_ model: AppModel, on day: String, _ sets: [(String, Bool, Double)]) throws -> String {
        clock = noon(day)
        model.startWorkout()
        let id = try XCTUnwrap(model.active?.id)
        for (name, warmup, reps) in sets {
            let entry = model.library.catalogue.first { $0.name == name }
                ?? CatalogueExercise(name: name, pattern: "core", convention: .bodyweight, unilateral: false)
            var set = try XCTUnwrap(model.addSet(entry, side: .both))
            set.kind = .reps
            set.holdSeconds = nil
            set.reps = reps
            set.isWarmup = warmup
            model.update(set)
        }
        model.finishWorkout()
        return id
    }

    func testTalliesMatchSetsOfEachWorkout() throws {
        let model = try makeModel()
        let a = try log(model, on: "2026-11-10", [("Plank", true, 10), ("Plank", false, 10), ("Dead Bug", false, 8)])
        let b = try log(model, on: "2026-11-12", [("Dead Bug", false, 5)])
        let tallies = model.workoutTallies()
        XCTAssertEqual(tallies[a], WorkoutTally(exercises: 2, sets: 2, hasLogged: true))
        XCTAssertEqual(tallies[b]?.sets, 1)
        XCTAssertEqual(tallies[b]?.hasLogged, true)
        for workout in model.workouts {
            let sets = model.sets(of: workout)
            XCTAssertEqual(tallies[workout.id]?.sets ?? 0, sets.filter { !$0.isWarmup }.count)
            XCTAssertEqual(tallies[workout.id]?.exercises ?? 0, Set(sets.map(\.exercise)).count)
        }
    }

    func testExerciseUsesMostRecentFirst() throws {
        let model = try makeModel()
        try log(model, on: "2026-11-10", [("Plank", false, 10), ("Dead Bug", false, 8)])
        try log(model, on: "2026-11-12", [("Dead Bug", false, 8)])
        let uses = model.exerciseUses()
        XCTAssertEqual(uses.map(\.name), ["Dead Bug", "Plank"])
        XCTAssertEqual(uses.first?.sessions, 2)
        XCTAssertEqual(uses.first?.last, Day("2026-11-12"))
        XCTAssertEqual(uses.last?.sessions, 1)
    }

    func testWeekSummaryForARangeMatchesTheRollingWeek() throws {
        let model = try makeModel()
        try log(model, on: "2026-11-10", [("Plank", false, 10)])
        try log(model, on: "2026-11-12", [("Dead Bug", false, 8), ("Dead Bug", true, 8)])
        clock = noon("2026-11-12")
        XCTAssertEqual(model.weekSummary(), model.weekSummary(from: Day("2026-11-06")!, to: Day("2026-11-12")!))
        let one = model.weekSummary(from: Day("2026-11-11")!, to: Day("2026-11-12")!)
        XCTAssertEqual(one.sessions, 1)
        XCTAssertEqual(one.workingSets, 1)
    }
}
