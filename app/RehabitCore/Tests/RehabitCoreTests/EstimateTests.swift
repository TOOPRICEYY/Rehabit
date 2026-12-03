import XCTest
@testable import RehabitCore

/// Rows spread evenly from a watch's per-exercise totals are averages: load,
/// but no record and no load to judge a jump from. Made-up data only.
final class EstimateTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 in Detroit

    func model() throws -> AppModel {
        AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
    }

    @MainActor
    func testAnAverageFromTotalsIsNoRecordAndNoBaseForAJump() async throws {
        let m = try model()
        let note = "From Garmin totals: 3 sets, 30 reps, average weight."
        // Two watch sessions spread from totals at a 70 lb average, then one typed set at 100.
        for (back, id) in [(9.0, "g1"), (5.0, "g2")] {
            let start = clock.addingTimeInterval(-back * 86_400)
            m.importWorkouts([ImportedWorkout(sourceID: id, title: "Strength", start: start, end: start.addingTimeInterval(1800),
                                              sets: (0..<3).map { _ in ImportedSet(exercise: "Seated Cable Row", reps: 10, loadValue: 70, notes: note) })],
                             source: GarminSource.sourceName, inferSide: false)
        }
        XCTAssertEqual(m.allSets.filter(\.isEstimate).count, 6)
        XCTAssertNil(m.records(for: "Seated Cable Row", side: .both).heaviestLoad, "an average was kept as a record")
        m.startWorkout()
        let entry = CatalogueExercise(name: "Seated Cable Row", pattern: "row_horizontal", convention: .total, unilateral: false)
        var set = try XCTUnwrap(m.addSet(entry))
        set.loadValue = 100; set.reps = 8; m.update(set)
        XCTAssertTrue(m.recordsBroken(by: set).isEmpty, "the first measured session has nothing measured to beat")
        XCTAssertFalse(m.advice(for: set).contains { $0.kind == .intensityJump }, "judged against averages")
        // The averages still count as load on the tissues.
        XCTAssertTrue(m.ledgerHistory().contains { set in m.allSets.contains { $0.id == set.id && $0.isEstimate } })
    }
}
