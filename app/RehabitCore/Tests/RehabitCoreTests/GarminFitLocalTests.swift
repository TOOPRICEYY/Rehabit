import XCTest
@testable import RehabitCore

/// Checks the FIT reader against real downloads when a folder of them is
/// given in REHABIT_FIT_DIR (activity-id.zip files plus totals.json). Skipped
/// otherwise, so no personal data is needed in the repository.
final class GarminFitLocalTests: XCTestCase {
    func testRealDownloads() throws {
        guard let dir = ProcessInfo.processInfo.environment["REHABIT_FIT_DIR"] else { throw XCTSkip("REHABIT_FIT_DIR not set") }
        let totalsJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/totals.json"))) as? [[String: Any]] ?? []
        for entry in totalsJSON {
            let id = String(describing: entry["activityId"]!)
            guard let blob = try? Data(contentsOf: URL(fileURLWithPath: "\(dir)/\(id).zip")) else { continue }
            let fit = try FitDecoder.decode([UInt8](blob))
            let recorded = GarminSets.recorded(fit)
            let totals = ((entry["summarizedExerciseSets"] as? [[String: Any]]) ?? []).compactMap { x -> GarminSets.Totals? in
                guard let sets = (x["sets"] as? NSNumber)?.intValue, sets > 0 else { return nil }
                return GarminSets.Totals(name: (x["subCategory"] as? String) ?? (x["category"] as? String) ?? "UNKNOWN", sets: sets,
                                         reps: (x["reps"] as? NSNumber)?.intValue, maxWeightGrams: (x["maxWeight"] as? NSNumber)?.doubleValue)
            }
            let names = GarminSets.names(for: recorded, totals: totals)
            print("activity", id)
            for (i, set) in recorded.enumerated() {
                print("  ", names?[i] ?? "?", "reps", set.reps ?? -1, "kg", set.weightKg ?? 0, "dur", set.duration, "hr", set.averageHR ?? 0, set.peakHR ?? 0, "rest", set.restAfter ?? 0)
            }
            XCTAssertFalse(recorded.isEmpty)
        }
    }
}
