import XCTest
@testable import RehabitCore

/// Pain logged for a tissue that has no injury: kept, grouped by tissue and
/// side, carried through export, and never mixed into an injury's readings.
final class BodyPartPainTests: XCTestCase {
    let zone = TimeZone(identifier: "America/Detroit")!
    var clock = Date(timeIntervalSince1970: 0)

    func at(_ text: String) -> Date { GarminClient.localTime(text + ":00", zone: zone)! }

    func model(_ store: Store? = nil) throws -> AppModel {
        AppModel(store: try store ?? Store(path: ":memory:"), zone: zone, now: { [unowned self] in self.clock })
    }

    func testReadingsGroupByTissueAndSide() throws {
        clock = at("2026-12-17 09:00")
        let m = try model()
        XCTAssertNotNil(m.logBodyPartPain(tissue: "hamstrings", side: .left, pain: 3.2, type: .ache, notes: " long walk "))
        clock = at("2026-12-17 18:00")
        m.logBodyPartPain(tissue: "hamstrings", side: .left, pain: 2, flare: true, context: "stairs")
        m.logBodyPartPain(tissue: "hamstrings", side: .right, pain: 1)

        let parts = m.bodyPartPain
        XCTAssertEqual(parts.count, 2)
        let left = try XCTUnwrap(m.bodyPartPain(tissue: "hamstrings", side: .left))
        XCTAssertEqual(left.readings.map(\.pain), [3, 2])                     // half points, oldest first
        XCTAssertEqual(left.readings.map(\.moment), [.baseline, .flare])
        XCTAssertEqual(left.readings.first?.notes, "long walk")
        XCTAssertEqual(left.readings.first?.painType, .ache)
        XCTAssertEqual(left.readings.last?.context, "stairs")
        XCTAssertTrue(left.readings.allSatisfy { $0.parentID == nil && $0.injuryID == "body:hamstrings:left" })
        XCTAssertTrue(m.dueChecks.isEmpty, "nothing is scheduled for a body part")
    }

    func testUnknownTissueIsRefused() throws {
        let m = try model()
        XCTAssertNil(m.logBodyPartPain(tissue: "not_a_tissue", side: .left, pain: 2))
        XCTAssertNotNil(m.lastError)
        XCTAssertTrue(m.checks.isEmpty)
    }

    func testKeptApartFromInjuryOnSameTissue() throws {
        clock = at("2026-12-17 09:00")
        let m = try model()
        let injury = Injury(label: "Left calf strain", side: .left, onset: Day("2026-01-01")!, tissues: ["calf"])
        m.save(injury)
        XCTAssertEqual(m.activeInjuries(covering: "calf", side: .left).map(\.id), [injury.id])
        XCTAssertTrue(m.activeInjuries(covering: "calf", side: .right).isEmpty)
        m.logBodyPartPain(tissue: "calf", side: .left, pain: 4)
        XCTAssertTrue(m.painHistory(for: injury).isEmpty)
        XCTAssertNil(m.lastReading(injuryID: injury.id))
        // Deleting the injury leaves the body-part reading alone.
        m.deleteInjury(id: injury.id)
        XCTAssertEqual(m.bodyPartPain.count, 1)
    }

    func testSurvivesExportAndMerge() throws {
        clock = at("2026-12-17 09:00")
        let m = try model()
        m.logBodyPartPain(tissue: "glute_med", side: .right, pain: 2.5)
        let data = try m.store.snapshotJSON(at: clock)
        let snapshot = try Store.decodeSnapshot(data)
        XCTAssertEqual(snapshot.painChecks.first?.tissue, "glute_med")
        XCTAssertEqual(snapshot.painChecks.first?.side, .right)
        let other = try Store(path: ":memory:")
        try other.merge(snapshot)
        let n = try model(other)
        XCTAssertEqual(n.bodyPartPain(tissue: "glute_med", side: .right)?.readings.map(\.pain), [2.5])
    }

    func testDeleteOnlyRemovesBodyPartReadings() throws {
        clock = at("2026-12-17 09:00")
        let m = try model()
        let injury = Injury(label: "Right quad strain", side: .right, onset: Day("2026-05-03")!, tissues: ["quads"])
        m.save(injury)
        m.logBaseline(injury: injury, pain: 2)
        let reading = try XCTUnwrap(m.logBodyPartPain(tissue: "quads", side: .left, pain: 1))
        m.deleteInjuryReadingAttempt(m.painHistory(for: injury).first!.id)
        XCTAssertEqual(m.painHistory(for: injury).count, 1)
        m.deleteBodyPartReading(id: reading.id)
        XCTAssertTrue(m.bodyPartPain.isEmpty)
    }

    func testOlderRecordsWithoutTheFieldsStillRead() throws {
        let old = #"{"id":"c1","injuryID":"i1","moment":"baseline","dueAt":"2026-11-18T13:00:00Z","dueDay":"2026-11-18","notes":"","updatedAt":"2026-11-18T13:00:00Z"}"#
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = Stamp.decoding
        let check = try decoder.decode(PainCheck.self, from: Data(old.utf8))
        XCTAssertNil(check.tissue)
        XCTAssertFalse(check.isBodyPart)
        XCTAssertEqual(check.parentID, "i1")
    }
}

private extension AppModel {
    func deleteInjuryReadingAttempt(_ id: String) { deleteBodyPartReading(id: id) }
}
