import XCTest
@testable import RehabitCore

/// Inputs outside the shared fixture where the phone and the service compute
/// different load from the same record. Each expected number was computed by the
/// service (`importers/app.py` then `ledger.compute`) from the same data.
final class RoundFourParityAttackTests: XCTestCase {
    /// Weighted dips (+10 kg, then +20 kg two days later) on a phone with no body
    /// weight. The phone keeps the load unknown, so the second day counts at ratio 1
    /// (10 effective reps on the triceps). The service used to fill in its own
    /// profile's body weight and count 12.569. It now reads the phone's record as
    /// the phone does (`test_app_dips_with_no_body_weight_are_counted_as_the_phone_counts_them`):
    /// an unknown weight is not guessed.
    func testWeightedDipsWithNoBodyWeightMatchTheService() throws {
        let zone = TimeZone(identifier: "UTC")!
        let iso = ISO8601DateFormatter()
        let ledger = Ledger()
        let profile = Profile()                       // no body weight entered on the phone
        var sets: [LedgerSet] = []
        for (day, added) in [("2026-03-02", 10.0), ("2026-03-04", 20.0)] {
            let workout = Workout(title: "Push", start: iso.date(from: day + "T17:00:00Z")!,
                                  end: iso.date(from: day + "T18:00:00Z")!, zone: zone)
            let set = WorkoutSet(workout: workout, position: 0, exercise: "Dip", pattern: "dip", reps: 10,
                                 loadValue: added, loadUnit: .kg, convention: .bodyweightPlus)
            sets.append(ledger.ledgerSet(set, profile: profile))
        }
        let triceps = try XCTUnwrap(ledger.tissueDays(sets).first {
            $0.day == Day("2026-03-04")! && $0.tissue == "triceps" && $0.side == .left
        })
        XCTAssertEqual(triceps.dose, 10, accuracy: 0.001, "the service computes 10 from the same export")
    }

    /// Five one-hour rides at an average of 140 on resting 50; one recording's
    /// maximum is a sensor spike of 280. The phone keeps 280 (positive and finite),
    /// has five recordings, trusts 280 as the maximum and counts each ride at
    /// intensity (140 - 50) / (280 - 50) / 0.5 = 0.78: 11.7 reps on the quads. The
    /// service's importer drops a heart rate over 260, is left with four, trusts no
    /// maximum and counts each ride at intensity 1: 60 x 0.25 = 15.0.
    func testAMaxHeartRateSpikeGivesTheSameRideLoadAsTheService() throws {
        let ledger = Ledger()
        var resting: [Day: Double] = [:]
        var rides: [LedgerActivity] = []
        for i in 0..<5 {
            let day = Day("2026-03-0\(i + 2)")!
            resting[day] = 50
            rides.append(LedgerActivity(day: day, type: "cycling", name: "Ride", minutes: 60, averageHR: 140))
        }
        // As AppModel.trustedMaxHR does: every workout's recorded maximum that a person can have.
        let maxHR = ledger.observedMaxHR([170, 172, 175, 168, 280].compactMap { ActivitySummary.heartRate($0) })
        XCTAssertNil(ActivitySummary(type: "cycling", maxHeartRate: 280).maxHeartRate)
        XCTAssertNil(ActivitySummary(type: "running", steps: 250_000).steps)
        let sets = ledger.activitySets(rides, restingHR: resting, maxHR: maxHR)
        let quads = try XCTUnwrap(ledger.tissueDays(sets).first {
            $0.day == Day("2026-03-02")! && $0.tissue == "quads" && $0.side == .left
        })
        XCTAssertEqual(quads.dose, 15.0, accuracy: 0.001, "service computes 15.0 from the same export")
    }
}
