import XCTest
@testable import RehabitCore

/// Strength sessions read from Garmin's totals before per-set reading existed
/// get their sets as recorded once: the first Garmin read reaches back 90 days,
/// downloads files only for sessions whose sets are all estimated, and is not repeated.
final class GarminBackfillTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    let clock = Date(timeIntervalSince1970: 1_795_000_000)       // 2026-11-17

    /// Two strength sessions: one 28 days back, one 2 days back. Each has two
    /// pull-up sets (15 reps) then two seated cable row sets (16 reps, top 45.4 kg).
    let listing = """
        [{"activityId":101,"activityName":"Strength","activityType":{"typeKey":"strength_training"},
          "startTimeLocal":"2026-10-20 17:00:00","startTimeGMT":"2026-10-20 21:00:00","duration":1800,
          "summarizedExerciseSets":[{"category":"PULL_UP","subCategory":"PULL_UP","sets":2,"reps":15,"volume":0},
                                    {"category":"ROW","subCategory":"SEATED_CABLE_ROW","sets":2,"reps":16,"volume":726000,"maxWeight":45400}]},
         {"activityId":102,"activityName":"Strength","activityType":{"typeKey":"strength_training"},
          "startTimeLocal":"2026-11-15 17:00:00","startTimeGMT":"2026-11-15 22:00:00","duration":1800,
          "summarizedExerciseSets":[{"category":"PULL_UP","subCategory":"PULL_UP","sets":2,"reps":15,"volume":0},
                                    {"category":"ROW","subCategory":"SEATED_CABLE_ROW","sets":2,"reps":16,"volume":726000,"maxWeight":45400}]}]
        """

    @MainActor
    func testRunsOnceAndOnlyTouchesEstimatedSessions() async throws {
        let fake = FakeGarmin(expires: clock.timeIntervalSince1970 + 86_400)
        fake.answers = [("activitylist-service", listing)]
        let time = clock
        let client = GarminClient(apiKey: "key", transport: fake, now: { time })
        let m = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [clock] in clock })

        // Before this build: no files read, so both sessions hold sets spread from totals.
        var p = m.profile; p.garminSetsBackfilled = true; m.profile = p
        _ = await m.importGarminWorkouts(from: client, days: 30)
        XCTAssertEqual(m.workouts.count, 2)
        XCTAssertTrue(m.workouts.flatMap { m.sets(of: $0) }.allSatisfy(\.isEstimate))
        // The person set the older session's pull-ups to the left side by hand.
        let older = try XCTUnwrap(m.workouts.first { $0.startDay == Day("2026-10-20")! })
        for var set in m.sets(of: older) where set.exercise.lowercased().contains("pull") {
            set.side = .left; set.sideInferred = false; m.update(set)
        }
        // The newer session has a set typed into by hand: it is not touched.
        let newer = try XCTUnwrap(m.workouts.first { $0.startDay == Day("2026-11-15")! })
        var typed = try XCTUnwrap(m.sets(of: newer).first)
        typed.estimated = nil; typed.notes = "felt easy"; m.update(typed)

        // This build: the first read goes back 90 days and reads the older session's file.
        p = m.profile; p.garminSetsBackfilled = false; m.profile = p
        fake.files = [("/download-service/files/activity/101", GarminFitTests.deflated),
                      ("/download-service/files/activity/102", GarminFitTests.deflated)]
        fake.asked = []
        let first = await m.importGarminWorkouts(from: client, days: 14)
        XCTAssertEqual(first?.workoutsUpdated, 1)
        XCTAssertTrue(m.profile.garminSetsBackfilled)
        XCTAssertTrue(fake.asked.contains { $0.url.contains("startDate=2026-08-20") }, "reaches back 90 days")
        XCTAssertTrue(fake.asked.contains { $0.url.contains("/activity/101") })
        XCTAssertFalse(fake.asked.contains { $0.url.contains("/activity/102") }, "a session with a set typed by hand is left alone")

        let replaced = m.sets(of: try XCTUnwrap(m.workouts.first { $0.startDay == Day("2026-10-20")! }))
        XCTAssertEqual(replaced.map(\.reps), [6, 9, 8, 8])
        XCTAssertFalse(replaced.contains(where: \.isEstimate))
        XCTAssertEqual(replaced.filter { $0.exercise.lowercased().contains("pull") }.map(\.side), [.left, .left], "the hand-set side stays")
        XCTAssertEqual(replaced.compactMap(\.peakHeartRate), [106, 139, 100, 100])
        XCTAssertTrue(m.sets(of: try XCTUnwrap(m.workouts.first { $0.startDay == Day("2026-11-15")! })).contains { $0.notes == "felt easy" })

        // Not repeated: the next read keeps its own window and downloads nothing more.
        fake.asked = []
        let again = await m.importGarminWorkouts(from: client, days: 14)
        XCTAssertEqual(again?.workoutsUpdated, 0)
        XCTAssertFalse(fake.asked.contains { $0.url.contains("startDate=2026-08-20") })
        XCTAssertFalse(fake.asked.contains { $0.url.contains("/download-service/") })
    }

    /// A file that could not be downloaded is tried again on the next read, even
    /// once the session is older than the usual window; one read but impossible to
    /// name is marked and never downloaded again.
    @MainActor
    func testUnavailableIsRetriedAndUnmatchedIsNot() async throws {
        let fake = FakeGarmin(expires: clock.timeIntervalSince1970 + 86_400)
        fake.answers = [("activitylist-service", listing)]
        let time = clock
        let client = GarminClient(apiKey: "key", transport: fake, now: { time })
        let m = AppModel(store: try Store(path: ":memory:"), zone: zone, now: { [clock] in clock })

        // First read: Garmin refuses every file. Both sessions keep spread sets.
        _ = await m.importGarminWorkouts(from: client, days: 14)
        XCTAssertTrue(m.workouts.flatMap { m.sets(of: $0) }.allSatisfy(\.isEstimate))
        XCTAssertEqual(fake.asked.filter { $0.url.contains("/download-service/") }.count, 1, "stops at the first refusal")
        XCTAssertTrue(m.profile.garminSetsBackfilled)

        // Second read: the older session's file can be named; the newer one's file is
        // something else (a file with no sets in it), so it cannot be named.
        fake.files = [("/download-service/files/activity/101", GarminFitTests.deflated),
                      ("/download-service/files/activity/102", GarminFitTests.stored.prefix(40).map { $0 })]
        fake.asked = []
        let second = await m.importGarminWorkouts(from: client, days: 14)
        XCTAssertTrue(fake.asked.contains { $0.url.contains("startDate=2026-08-20") }, "reaches back while sessions wait")
        XCTAssertEqual(second?.workoutsUpdated, 1)
        let older = try XCTUnwrap(m.workouts.first { $0.startDay == Day("2026-10-20")! })
        XCTAssertEqual(m.sets(of: older).map(\.reps), [6, 9, 8, 8])
        let newer = try XCTUnwrap(m.workouts.first { $0.startDay == Day("2026-11-15")! })
        XCTAssertEqual(newer.garminSetsChecked, true)
        XCTAssertTrue(m.sets(of: newer).allSatisfy(\.isEstimate))

        // Third read: nothing waits, so the usual window and no downloads.
        fake.asked = []
        _ = await m.importGarminWorkouts(from: client, days: 14)
        XCTAssertFalse(fake.asked.contains { $0.url.contains("startDate=2026-08-20") })
        XCTAssertFalse(fake.asked.contains { $0.url.contains("/download-service/") })
    }
}
