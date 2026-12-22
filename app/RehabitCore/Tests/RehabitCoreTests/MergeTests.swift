import XCTest
@testable import RehabitCore

/// A strength session recorded by the watch and logged on the phone at once,
/// made one: the log's sets, the watch's heart rate. Made-up data.
@MainActor
final class MergeTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    let began = Date(timeIntervalSince1970: 1_795_000_000)
    var clock = Date(timeIntervalSince1970: 1_795_000_000)

    func model() throws -> AppModel { AppModel(store: try Store(path: ":memory:"), zone: zone, now: { self.clock }) }
    func at(_ seconds: Double) -> Date { began.addingTimeInterval(seconds) }

    /// Presses marked done at these seconds, and a workout of 30 minutes.
    @discardableResult
    func log(_ m: AppModel, marks: [Double], load: Double = 30, side: Side = .right, name: String = "Bench Press (Dumbbell)") throws -> Workout {
        clock = at(0)
        m.startWorkout(title: "Push")
        for mark in marks {
            var set = try XCTUnwrap(m.addSet(try XCTUnwrap(m.library.catalogue.first { $0.name == name }), side: side))
            set.loadValue = load; set.loadUnit = .lb; set.reps = 8
            m.update(set)
            clock = at(mark)
            m.setDone(true, set)
        }
        clock = at(1800)
        m.finishWorkout()
        return try XCTUnwrap(m.workouts.first { AppModel.isNative($0) })
    }

    /// Heart rate at 100, and 100 + 10 for each set done while in it. From one minute before the workout.
    func heart(_ timed: [(Double, Double, Int?)], through: Int = 1920, base: UInt8 = 100) -> HeartReading {
        var bpm = [UInt8](repeating: base, count: through)
        for (i, t) in timed.enumerated() { for s in Int(t.0)..<Int(t.0 + t.1) { bpm[s] = UInt8(110 + 10 * i) } }
        return HeartReading(start: at(-60), bpm: Data(bpm), sets: timed.map { .init(start: $0.0, seconds: $0.1, reps: $0.2, rest: 90) })
    }

    func watch(_ m: AppModel, _ sets: [ImportedSet], heart: HeartReading?, id: String = "1") {
        var item = ImportedWorkout(sourceID: id, title: "Strength", start: at(-60), end: at(1860), sets: sets)
        item.heart = heart
        m.importWorkouts([item], source: GarminSource.sourceName, inferSide: false)
    }

    func press(_ load: Double?) -> ImportedSet { ImportedSet(exercise: "Dumbbell Bench Press", reps: 8, loadValue: load) }

    func testMergingKeepsTheLogAndTakesTheHeartRateAndNothingCountsTwice() async throws {
        let m = try model()
        let logged = try log(m, marks: [300, 500, 700])
        let alone = m.ledgerHistory().count
        // Each set ended ten seconds before it was marked: the trace begins a minute earlier.
        watch(m, [press(30), press(30), press(30)], heart: heart([(320, 30, 8), (520, 30, 8), (720, 30, 8)]))
        XCTAssertEqual(m.workouts.count, 2)
        let offer = try XCTUnwrap(m.mergeOffers.first)
        XCTAssertEqual(offer.items.map(\.choice), [.logged]); XCTAssertTrue(offer.addsNothing)
        XCTAssertEqual(m.workouts.count, 2, "an offer changes nothing")

        m.merge(offer)
        XCTAssertEqual(m.workouts.map(\.id), [logged.id]); XCTAssertEqual(m.mergedSessions.count, 1)
        XCTAssertEqual(m.ledgerHistory().count, alone)
        let sets = m.sets(of: logged)
        XCTAssertEqual(sets.map(\.peakHeartRate), [110, 120, 130]); XCTAssertEqual(sets.map(\.averageHeartRate), [110, 120, 130])
        XCTAssertEqual(sets.map(\.durationSeconds), [30, 30, 30]); XCTAssertEqual(sets.map(\.restAfterSeconds), [90, 90, 90])
        XCTAssertEqual(sets.map(\.loadValue), [30, 30, 30]); XCTAssertEqual(sets.map(\.side), [.right, .right, .right])
        XCTAssertEqual(m.heartTraces(for: logged).first?.bpm.count, 1920, "every second is kept")
        XCTAssertTrue(m.mergeOffers.isEmpty && m.sessionOverlaps.isEmpty)

        // Reading Garmin again brings nothing back.
        watch(m, [press(30), press(30), press(30)], heart: nil)
        XCTAssertEqual(m.workouts.count, 1); XCTAssertNil(m.lastError)

        m.separate(try XCTUnwrap(m.merged(into: logged).first))
        XCTAssertEqual(m.workouts.count, 2); XCTAssertTrue(m.mergedSessions.isEmpty)
        XCTAssertEqual(m.sets(of: logged).compactMap(\.peakHeartRate), []); XCTAssertEqual(m.sets(of: logged).compactMap(\.durationSeconds), [])
        XCTAssertTrue(m.mergeOffers.isEmpty, "not offered again once taken apart")
        XCTAssertEqual(m.mergePartners(for: logged).count, 1, "still possible by hand")
        XCTAssertNil(m.lastError)
    }

    func testWhatOnlyTheWatchHasIsAddedAndLeavesAgain() async throws {
        let m = try model()
        let logged = try log(m, marks: [300], load: 20, side: .left)
        watch(m, [press(35), ImportedSet(exercise: "Lat Pulldown", reps: 10, loadValue: 100), ImportedSet(exercise: "Unknown", reps: 9)], heart: nil)
        var offer = try XCTUnwrap(m.mergeOffers.first)
        // Another weight than the left side's: the right side. The pulldown is new. A set with no name is nothing to add.
        XCTAssertEqual(offer.items.map(\.choice), [.add(.right), .add(.both), .leaveOut])
        XCTAssertFalse(offer.addsNothing)
        offer.items[1].choice = .leaveOut
        m.merge(offer)
        XCTAssertEqual(m.sets(of: logged).map(\.side), [.left, .right])
        XCTAssertEqual(m.sets(of: logged).map(\.loadValue), [20, 35])
        XCTAssertTrue(m.awaitsHeartRate(logged))
        m.separate(try XCTUnwrap(m.merged(into: logged).first))
        XCTAssertEqual(m.sets(of: logged).map(\.side), [.left])
        XCTAssertEqual(m.sets(of: try XCTUnwrap(m.workouts.first { AppModel.isFromWatch($0) })).count, 3)
        XCTAssertNil(m.lastError)
    }

    func testTheOtherArmsSetsOnTheWatchAreNotTheTimesOfTheLoggedOnes() async throws {
        let m = try model()
        // The left arm logged here, the right on the watch, as many sets of each, in turn.
        let logged = try log(m, marks: [300, 500], load: 20, side: .left)
        let right = [36.0, 37.0].map {
            ImportedSet(exercise: "Dumbbell Bench Press", reps: 8, loadValue: 35, durationSeconds: $0, averageHeartRate: 150, peakHeartRate: 150, restAfterSeconds: 90)
        }
        var reading = heart([(390, 36, 8), (590, 37, 8)])
        reading.sets[0].seconds = 36; reading.sets[1].seconds = 37
        watch(m, right, heart: reading)
        m.merge(try XCTUnwrap(m.mergeOffers.first))
        let sets = m.sets(of: logged)
        XCTAssertEqual(sets.map(\.side), [.left, .left, .right, .right])
        XCTAssertEqual(sets.map(\.averageHeartRate), [100, 100, 150, 150], "the seconds before each mark, not the right arm's sets")
        XCTAssertEqual(sets.map(\.durationSeconds), [nil, nil, 36, 37])
        XCTAssertNil(m.lastError)
    }

    /// Two workouts logged while the watch recorded one session, as on a day of pec work and then rehab.
    func testTwoLoggedWorkoutsInOneRecordingShareItAndNothingIsAddedTwice() async throws {
        let m = try model()
        let press = try log(m, marks: [300, 500])                       // 0 to 30 minutes
        clock = at(2100)
        m.startWorkout(title: "Legs")
        for mark in [2300.0, 2500] {
            var set = try XCTUnwrap(m.addSet(try XCTUnwrap(m.library.catalogue.first { $0.name == "Leg Press (Machine)" }), side: .both))
            set.loadValue = 118; set.loadUnit = .lb; set.reps = 7
            m.update(set)
            clock = at(mark)
            m.setDone(true, set)
        }
        clock = at(2700)
        m.finishWorkout()
        let legs = try XCTUnwrap(m.workouts.first { $0.title == "Legs" })
        var item = ImportedWorkout(sourceID: "1", title: "Strength", start: at(-60), end: at(2760), sets: [
            self.press(30), ImportedSet(exercise: "Leg Press (Machine)", reps: 7, loadValue: 118),
            ImportedSet(exercise: "Lat Pulldown", reps: 10, loadValue: 100, estimated: true)])
        // The watch's set button was pressed twice only, early on.
        var bpm = [UInt8](repeating: 100, count: 2820)
        for s in 1900..<2820 { bpm[s] = 140 }
        item.heart = nil
        m.importWorkouts([item], source: GarminSource.sourceName, inferSide: false)
        XCTAssertEqual(m.mergeOffers.count, 1)
        let offer = try XCTUnwrap(m.mergeOffers.first)
        XCTAssertEqual(offer.logged.id, press.id, "the longer one"); XCTAssertEqual(offer.also.map(\.id), [legs.id])
        XCTAssertEqual(offer.items.map(\.choice), [.logged, .logged, .add(.both)], "the leg press is in the other workout")
        XCTAssertEqual(offer.items.map(\.loggedIn), ["Push", "Legs", nil], "with two workouts, each line says which")
        m.merge(offer)
        XCTAssertEqual(m.workouts.count, 2); XCTAssertTrue(m.mergeOffers.isEmpty && m.sessionOverlaps.isEmpty)
        XCTAssertEqual(m.sets(of: press).count, 3); XCTAssertEqual(m.sets(of: legs).count, 2)

        // The file is read after the merge: heart rate for both, each from its own time.
        item.heart = HeartReading(start: at(-60), bpm: Data(bpm), sets: [.init(start: 320, seconds: 30, reps: 7, rest: 90), .init(start: 520, seconds: 30, reps: 7, rest: 90)])
        m.importWorkouts([item], source: GarminSource.sourceName, inferSide: false)
        XCTAssertEqual(m.sets(of: legs).map(\.averageHeartRate), [140, 140]); XCTAssertEqual(m.sets(of: legs).map(\.durationSeconds), [nil, nil])
        XCTAssertEqual(m.sets(of: press).prefix(2).map(\.averageHeartRate), [100, 100]); XCTAssertEqual(m.sets(of: press).prefix(2).map(\.durationSeconds), [30, 30])
        let part = try XCTUnwrap(m.heartTraces(for: legs).first)
        XCTAssertEqual(part.start, at(2040)); XCTAssertEqual(part.bpm.count, 720); XCTAssertTrue(part.sets.isEmpty)

        // Taken apart from the second workout, all of it goes.
        m.separate(try XCTUnwrap(m.merged(into: legs).first))
        XCTAssertEqual(m.workouts.count, 3); XCTAssertEqual(m.sets(of: press).count, 2)
        XCTAssertEqual((m.sets(of: press) + m.sets(of: legs)).compactMap(\.averageHeartRate), [])
        XCTAssertTrue(m.mergeOffers.isEmpty)
        XCTAssertNil(m.lastError)
    }

    func testSetsAddedFromTotalsAreTakenAgainOnceTheFileIsRead() async throws {
        let m = try model()
        let logged = try log(m, marks: [300])
        func row(_ load: Double, _ reps: Double, estimated: Bool) -> ImportedSet {
            ImportedSet(exercise: "Lat Pulldown", reps: reps, loadValue: load, estimated: estimated)
        }
        watch(m, [row(105, 9, estimated: true), row(105, 9, estimated: true)], heart: nil)
        var offer = try XCTUnwrap(m.mergeOffers.first)
        offer.items[0].choice = .add(.left)
        m.merge(offer)
        XCTAssertEqual(m.sets(of: logged).map(\.loadValue), [30, 105, 105])
        watch(m, [row(100, 10, estimated: false), row(110, 8, estimated: false)], heart: heart([]))
        XCTAssertEqual(m.sets(of: logged).map(\.loadValue), [30, 100, 110]); XCTAssertEqual(m.sets(of: logged).map(\.side), [.right, .left, .left])
        XCTAssertEqual(m.workouts.count, 1)
        m.separate(try XCTUnwrap(m.merged(into: logged).first))
        XCTAssertEqual(m.sets(of: logged).count, 1)
        XCTAssertNil(m.lastError)
    }

    func testAMergedWorkoutIsDeletedAndRestoredAsOne() async throws {
        let m = try model()
        let logged = try log(m, marks: [300, 500])
        watch(m, [press(30), press(30)], heart: heart([(320, 30, 8), (520, 30, 8)]))
        m.merge(try XCTUnwrap(m.mergeOffers.first))
        m.deleteWorkout(logged)
        XCTAssertTrue(m.workouts.isEmpty, "the watch's copy does not come up in its place")
        XCTAssertEqual(m.recentlyDeleted.count, 1)
        XCTAssertTrue(m.restoreWorkout(id: logged.id))
        XCTAssertEqual(m.workouts.map(\.id), [logged.id]); XCTAssertEqual(m.mergedSessions.count, 1)
        XCTAssertEqual(m.heartTraces(for: logged).first?.bpm.count, 1920)
        // And through a copy of everything.
        let copy = try Store(path: ":memory:")
        try copy.merge(try Store.decodeSnapshot(try m.store.snapshotJSON(at: clock)))
        let other = AppModel(store: copy, zone: zone, now: { self.clock })
        XCTAssertEqual(other.workouts.map(\.id), [logged.id]); XCTAssertEqual(other.heartTraces(for: logged), m.heartTraces(for: logged))
        XCTAssertNil(m.lastError)
    }

    func testAHeartRateThatArrivesLaterFillsTheSets() async throws {
        let m = try model()
        let logged = try log(m, marks: [300, 500])
        watch(m, [press(30), press(30)], heart: nil)
        m.merge(try XCTUnwrap(m.mergeOffers.first))
        XCTAssertEqual(m.sets(of: logged).compactMap(\.peakHeartRate), [])
        watch(m, [press(30), press(30)], heart: heart([(320, 30, 8), (520, 30, 8)]))
        XCTAssertEqual(m.sets(of: logged).map(\.peakHeartRate), [110, 120]); XCTAssertFalse(m.awaitsHeartRate(logged))
        // A file with no heart rate is an answer too, and not asked for again.
        let n = try model()
        let second = try log(n, marks: [300])
        watch(n, [press(30)], heart: HeartReading())
        n.merge(try XCTUnwrap(n.mergeOffers.first))
        XCTAssertFalse(n.awaitsHeartRate(second)); XCTAssertTrue(n.heartTraces(for: second).isEmpty)
    }

    func testAWatchWhoseSetButtonWasNotPressedStillGivesEachSetItsHeartRate() async throws {
        let m = try model()
        let logged = try log(m, marks: [300, 500, 505])
        var reading = heart([(320, 40, nil), (520, 40, nil)])
        reading.sets = [.init(start: 0, seconds: 1900)]           // one "set" as long as the session
        watch(m, [], heart: reading)
        m.merge(try XCTUnwrap(m.mergeOffers.first))
        let sets = m.sets(of: logged)
        XCTAssertEqual(sets.map(\.peakHeartRate), [110, 120, nil], "a set ticked off with the one before says nothing of when it was done")
        XCTAssertEqual(sets.compactMap(\.durationSeconds), [], "the watch did not time these")
    }

    func testSetsTickedOffLateAreMatchedByTheirOrder() async throws {
        let m = try model()
        let logged = try log(m, marks: [1700, 1702, 1704])
        watch(m, [press(30), press(30), press(30)], heart: heart([(320, 30, 8), (520, 30, 7), (720, 30, 8)]))
        m.merge(try XCTUnwrap(m.mergeOffers.first))
        XCTAssertEqual(m.sets(of: logged).map(\.peakHeartRate), [110, 120, 130])
    }

    func testTwoSessionsOfOneDayAreOfferedOnlyWhereTheyOverlapAndKeptApartWhenAsked() async throws {
        let m = try model()
        let logged = try log(m, marks: [300])
        var later = ImportedWorkout(sourceID: "2", title: "Strength", start: at(3600), end: at(5400), sets: [press(30)])
        later.heart = HeartReading()
        m.importWorkouts([later], source: GarminSource.sourceName, inferSide: false)
        XCTAssertTrue(m.mergeOffers.isEmpty)
        XCTAssertEqual(m.mergePartners(for: logged).count, 1)
        watch(m, [press(30)], heart: nil)
        XCTAssertEqual(m.mergeOffers.count, 1); XCTAssertEqual(m.today().overlaps, 1)
        m.keepApart(m.mergeOffers[0])
        XCTAssertTrue(m.mergeOffers.isEmpty)
        XCTAssertEqual(m.workouts.count, 3)
    }

    /// The whole way: Garmin's file downloaded on the first read, and merging without asking when that is on.
    func testGarminsFileGivesTheTraceAndAClearMergeNeedsNoAsking() async throws {
        let start = GarminClient.localTime("2026-11-15 17:00:00", zone: zone)!
        clock = start
        let m = try model()
        m.startWorkout()
        var set = try XCTUnwrap(m.addSet(try XCTUnwrap(m.library.catalogue.first { $0.name == "Pull-Up" })))
        set.reps = 6; m.update(set); m.setDone(true, set)
        clock = start.addingTimeInterval(1800); m.finishWorkout()
        var p = m.profile; p.mergesWatchSessions = true; m.profile = p
        let fake = FakeGarmin(expires: 1_795_000_000 + 86_400)
        fake.answers = [("activitylist-service", """
            [{"activityId":102,"activityName":"Strength","activityType":{"typeKey":"strength_training"},
              "startTimeLocal":"2026-11-15 17:00:00","startTimeGMT":"2026-11-15 22:00:00","duration":1800,
              "summarizedExerciseSets":[]}]
            """)]
        fake.files = [("/download-service/files/activity/102", GarminFitTests.deflated)]
        let time = clock
        _ = await m.importGarminWorkouts(from: GarminClient(apiKey: "key", transport: fake, now: { time }), days: 14)
        XCTAssertNil(m.lastError)
        XCTAssertEqual(m.workouts.count, 1); XCTAssertEqual(m.mergedSessions.count, 1)
        let reading = HeartReading(fit: try FitDecoder.decode(GarminFitTests.deflated))
        XCTAssertFalse(reading.bpm.isEmpty); XCTAssertEqual(reading.sets.count, 4)
        XCTAssertEqual(m.heartTraces(for: m.workouts[0]).first?.bpm, reading.bpm)
        fake.asked = []
        _ = await m.importGarminWorkouts(from: GarminClient(apiKey: "key", transport: fake, now: { time }), days: 14)
        XCTAssertFalse(fake.asked.contains { $0.url.contains("/download-service/") }, "read once")
    }
}
