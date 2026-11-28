import RehabitCore
import SwiftUI

/// Garmin: a personal API key once, then its status and Refresh now, which
/// runs the same read as the automatic refresh (recovery values and sessions).
struct GarminView: View {
    @Environment(AppModel.self) private var model
    @State private var log = RefreshLog.shared
    @State private var key = ""
    @State private var note = ""
    @State private var checking = false

    var body: some View {
        let running = log.running.contains(.garmin)
        Form {
            Section {
                TimelineView(.everyMinute) { context in
                    StatusLine(status: ConnectionStatus.garmin(log, now: context.date), font: .body)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("garmin-status")
                }
                if log.garminConnected {
                    if let result = log.lastResult[.garmin] {
                        Text(result).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button(running ? "Refreshing…" : "Refresh now") {
                        Task { await AutoRefresh.refresh(.garmin, model, interactive: true) }
                    }
                    .disabled(running)
                } else {
                    SecureField("Personal API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(checking ? "Checking…" : "Connect") { connect() }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || checking)
                }
                if !note.isEmpty { Text(note).font(.footnote) }
            } footer: {
                Text(log.garminConnected
                     ? "Reads HRV, resting heart rate, sleep, steps and activities; writes nothing."
                     : "Paste the personal API key from your Garmin Connect account. It stays in this phone's Keychain.")
            }
            if log.garminConnected {
                Section {
                    Button("Remove the Garmin key", role: .destructive) {
                        Keychain.delete(GarminAccount.keyName)
                        log.setGarminConnected(false)
                        note = "The key was removed from this phone."
                    }
                }
            }
        }
        .navigationTitle("Garmin")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { log.checkGarmin() }
    }

    /// Checks the key with Garmin, keeps it, then reads straight away.
    private func connect() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        checking = true
        note = ""
        Task {
            do {
                try await GarminClient(apiKey: trimmed, transport: URLSessionTransport()).verify()
                if Keychain.write(GarminAccount.keyName, trimmed) {
                    key = ""
                    log.setGarminConnected(true)
                    checking = false
                    await AutoRefresh.refresh(.garmin, model, interactive: true)
                } else {
                    note = "The key works, but it could not be saved to the Keychain."
                }
            } catch {
                note = String(describing: error)
            }
            checking = false
        }
    }
}
