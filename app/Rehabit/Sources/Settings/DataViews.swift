import CoreTransferable
import RehabitCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Export files

/// An export, written only when the share sheet asks for it. The records are
/// read on the main actor; the JSON is built and the file written off it.
/// Files are written with complete protection and cleared the next time
/// Settings opens, since they hold all the health data.
struct ExportFile: Transferable {
    enum Kind {
        case csv, json
        var fileName: String { self == .csv ? "rehabit-export.csv" : "rehabit-export.json" }
    }

    let kind: Kind
    let spreadsheet: @MainActor () -> String
    let snapshot: @MainActor () -> Snapshot?

    /// One row per set of every finished workout, in the columns of a Hevy export.
    static func spreadsheet(_ model: AppModel) -> ExportFile {
        ExportFile(kind: .csv, spreadsheet: { model.exportCSV() }, snapshot: { nil })
    }

    /// Every workout, set, injury, pain reading and daily value.
    static func everything(_ model: AppModel) -> ExportFile {
        ExportFile(kind: .json, spreadsheet: { "" }, snapshot: { model.exportSnapshot() })
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            SentTransferredFile(try await file.write())
        }
        .exportingCondition { $0.kind == .csv }
        FileRepresentation(exportedContentType: .json) { file in
            SentTransferredFile(try await file.write())
        }
        .exportingCondition { $0.kind == .json }
    }

    private static var folder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
    }

    /// Clears files left from an earlier share.
    static func removeOld() { try? FileManager.default.removeItem(at: folder) }

    private func write() async throws -> URL {
        let data: Data
        switch kind {
        case .csv:
            data = Data(await spreadsheet().utf8)
        case .json:
            guard let records = await snapshot() else { throw CocoaError(.fileWriteUnknown) }
            data = try Store.encodeSnapshot(records)
        }
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let url = Self.folder.appendingPathComponent(kind.fileName)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}

// MARK: - Recently deleted

/// Workouts deleted on this phone in the last 30 days, each with a way back.
/// The list is read when the page opens and after a restore, not on every render.
struct RecentlyDeletedView: View {
    @Environment(AppModel.self) private var model
    @State private var deleted: [DeletedWorkout] = []
    @State private var result = ""

    var body: some View {
        List {
            if !result.isEmpty {
                Section {
                    Text(result).font(.callout)
                }
            }
            Section {
                if deleted.isEmpty {
                    Text("Nothing deleted").foregroundStyle(.secondary)
                }
                ForEach(deleted) { item in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.workout.title)
                            Text("\(item.workout.start.formatted(date: .abbreviated, time: .shortened)) · \(Format.count(item.sets, "set"))")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("Deleted \(item.deletedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        Spacer()
                        Button("Restore") { restore(item) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Restore \(item.workout.title)")
                    }
                }
            } footer: {
                Text("Kept for 30 days.")
            }
        }
        .navigationTitle("Recently deleted")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { deleted = model.recentlyDeleted }
    }

    private func restore(_ item: DeletedWorkout) {
        if model.restoreWorkout(id: item.id) {
            result = "\(item.workout.title) is back in your workouts."
        } else {
            result = model.lastError.map { "\(item.workout.title) could not be restored: \($0)" }
                ?? "\(item.workout.title) could not be restored. Its copy may have passed 30 days."
        }
        deleted = model.recentlyDeleted
    }
}
