import XCTest
#if canImport(Observation)
import Observation
#endif
@testable import RehabitCore

/// The load numbers are kept between questions. Kept numbers must never
/// outlive what they were worked out from, and a screen that read a kept
/// number must still be told when it changes. Made-up data only.
final class LoadCacheTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 1_795_000_000)   // 2026-11-18 in Detroit

    func model() throws -> AppModel {
        AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
    }
    func week(_ m: AppModel, _ tissue: String, _ side: Side = .right) -> Double {
        m.tissueWeeks().first { $0.tissue.id == tissue && $0.side == side }?.week ?? 0
    }
    func extensionSet(_ m: AppModel) throws -> WorkoutSet {
        let entry = try XCTUnwrap(m.library.catalogue.first { $0.name == "Leg Extension (Machine)" })
        var set = try XCTUnwrap(m.addSet(entry)); set.loadValue = 100; set.reps = 10
        m.update(set)
        return set
    }

    @MainActor
    func testASetTypedAfterTheWeekWasReadChangesTheWeek() async throws {
        let m = try model()
        m.startWorkout()
        var set = try extensionSet(m)
        let before = week(m, "quads")
        XCTAssertGreaterThan(before, 0)
        XCTAssertEqual(week(m, "quads"), before)                       // read again: the kept number
        set.reps = 20; m.update(set)
        XCTAssertGreaterThan(week(m, "quads"), before, "the week kept from before the edit was shown")
        m.removeSet(id: set.id)
        XCTAssertEqual(week(m, "quads"), 0)
    }

    @MainActor
    func testStepsStoredAfterTheWeekWasReadChangeTheWeek() async throws {
        let m = try model()
        let today = Day(clock, in: zone)
        XCTAssertEqual(week(m, "calf"), 0)
        m.saveDailyMetrics([DailyMetric(day: today, metric: MetricName.steps, value: 8000, source: "test")])
        let walked = week(m, "calf")
        XCTAssertGreaterThan(walked, 0, "steps stored after the first reading were not counted")
        m.saveDailyMetrics([DailyMetric(day: today, metric: MetricName.steps, value: 16000, source: "test")])
        XCTAssertGreaterThan(week(m, "calf"), walked)
        XCTAssertEqual(m.firstStepDay, today)
        m.saveDailyMetrics([DailyMetric(day: today.adding(-3), metric: MetricName.steps, value: 5000, source: "test")])
        XCTAssertEqual(m.firstStepDay, today.adding(-3))
    }

    @MainActor
    func testTheWeekMovesOnAtMidnightAndEarlierWeeksAreTheirOwn() async throws {
        let m = try model()
        m.startWorkout(); _ = try extensionSet(m); m.finishWorkout()
        let now = week(m, "quads")
        XCTAssertGreaterThan(now, 0)
        XCTAssertEqual(m.tissueWeeks(weeksAgo: 1).first { $0.tissue.id == "quads" }?.week ?? 0, 0)
        XCTAssertEqual(week(m, "quads"), now)                          // the earlier week did not replace this one
        clock.addTimeInterval(8 * 86_400); m.refreshClock()
        XCTAssertEqual(week(m, "quads"), 0, "last week's load was still shown as this week's")
        XCTAssertEqual(m.tissueWeeks(weeksAgo: 1).first { $0.tissue.id == "quads" && $0.side == .right }?.week ?? 0, now, accuracy: 1e-9)
    }

    @MainActor
    func testAnActivityChangedAfterTheWeekWasReadChangesTheWeek() async throws {
        let m = try model()
        let start = clock.addingTimeInterval(-7200)
        m.importWorkouts([ImportedWorkout(sourceID: "1", title: "Evening Ride", start: start, end: start.addingTimeInterval(3600),
                                          activity: ActivitySummary(type: "road_biking", averageHeartRate: 140))],
                         source: GarminSource.sourceName, inferSide: false)
        XCTAssertGreaterThan(week(m, "quads"), 0)
        m.setActivityCountsAs(AppModel.notCounted, for: try XCTUnwrap(m.workouts.first), sameName: false)
        XCTAssertEqual(week(m, "quads"), 0, "a session marked as no load still counted")
        XCTAssertEqual(m.activityLoad(for: try XCTUnwrap(m.workouts.first))?.effectiveReps, 0)
    }

    #if canImport(Observation)
    /// A screen that drew from a kept number reads no stored record on the way.
    /// It must still be drawn again when a set, a step count or the clock changes.
    @MainActor
    func testAScreenThatReadAKeptNumberIsToldWhenItChanges() async throws {
        let m = try model()
        m.startWorkout()
        var set = try extensionSet(m)
        _ = m.tissueWeeks(); _ = m.today()                              // fill what is kept
        func changes(_ read: () -> Void, when change: () -> Void, _ what: String) {
            let told = expectation(description: what)
            told.assertForOverFulfill = false
            withObservationTracking(read) { told.fulfill() }
            change()
            wait(for: [told], timeout: 0.5)
        }
        changes({ _ = m.tissueWeeks() }, when: { set.reps = 12; m.update(set) }, "a set typed")
        _ = m.tissueWeeks()
        changes({ _ = m.tissueDetail("quads", side: .right) }, when: {
            m.saveDailyMetrics([DailyMetric(day: Day(clock, in: zone), metric: MetricName.steps, value: 9000, source: "test")])
        }, "steps stored")
        _ = m.today()
        changes({ _ = m.today() }, when: { m.refreshClock() }, "the clock")
        _ = m.activityOverlaps
        changes({ _ = m.activityOverlaps }, when: { m.finishWorkout() }, "a workout finished")
        _ = m.sets(named: "Leg Extension (Machine)")
        changes({ _ = m.sets(named: "Leg Extension (Machine)") }, when: { m.removeSet(id: set.id) }, "a set removed")
    }
    #endif
}
