import RehabitCore
import SwiftUI
import UniformTypeIdentifiers

/// Sync with the Mac: the iCloud Drive folder Rehabit writes its records to,
/// records prepared on the Mac waiting for review, and a records file picked by hand.
struct MacSyncView: View {
    @Environment(AppModel.self) private var model
    @State private var sync = MacSync.shared
    @State private var pickingFolder = false
    @State private var pickingRecords = false
    @State private var reviewing = false
    @State private var recordsError: String?

    var body: some View {
        Form {
            if let waiting = sync.inbox {
                Section {
                    IncomingCard(records: waiting) { reviewing = true }
                }
            }
            Section {
                if sync.isSetUp {
                    LabeledContent("Folder", value: sync.folderName ?? "Chosen")
                    LabeledContent("Last synced") {
                        if let last = sync.lastSync {
                            Text(last, format: .relative(presentation: .named))
                        } else {
                            Text("Not yet")
                        }
                    }
                    Button(sync.busy ? "Syncing…" : "Sync now") { sync.syncNow(model) }
                        .disabled(sync.busy)
                } else {
                    Button("Choose the Rehabit folder in iCloud Drive") { pickingFolder = true }
                }
                if let error = sync.lastError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                Text("After each change, Rehabit leaves a copy of your records in this folder for your Mac to read.")
            }
            Section {
                Button("Import a Rehabit file…") { pickingRecords = true }
                if let recordsError {
                    Text(recordsError).font(.footnote).foregroundStyle(.red)
                }
            }
            .fileImporter(isPresented: $pickingRecords, allowedContentTypes: [.json]) { result in
                pick(result)
            }
        }
        .navigationTitle("Mac sync")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if sync.isSetUp {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Choose another folder", systemImage: "folder") { pickingFolder = true }
                        Button("Stop syncing", systemImage: "xmark.circle", role: .destructive) { sync.forget() }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { sync.choose(url, model: model) }
        }
        .incomingRecordsSheet(isPresented: $reviewing)
    }

    /// A Rehabit records file picked by hand: read it once, then show what it would add.
    private func pick(_ result: Result<URL, Error>) {
        recordsError = nil
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            recordsError = "That file could not be read."
            return
        }
        do {
            if try sync.offerPicked(data, model: model).isEmpty {
                recordsError = "Everything in that file is already on this phone."
            } else {
                reviewing = true
            }
        } catch {
            recordsError = "That is not a Rehabit records file: \(error)"
        }
    }
}
