import RehabitCore
import SwiftUI

/// Settings, opened as a sheet from the profile button (RootView wraps it in a
/// NavigationStack with Done). Five short sections (records in and out are together under Data); anything with more to it
/// pushes a page of its own.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var log = RefreshLog.shared
    @State private var sync = MacSync.shared
    /// Read once when Settings opens: counting the trash also clears what is past 30 days.
    @State private var deletedCount = 0
    @State private var hevyImported = false

    var body: some View {
        Form {
            Section("You") {
                Picker("Unit", selection: profile(\.unit)) {
                    ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                NavigationLink {
                    BodyWeightView()
                } label: {
                    LabeledContent("Body weight",
                                   value: model.profile.bodyweightKg.map { Format.weight($0, model.profile.unit) } ?? "Not set")
                }
            }
            Section("Training") {
                Picker("Default rest", selection: profile(\.defaultRestSeconds)) {
                    ForEach(Array(Set(RoutineFormat.restChoices + [model.profile.defaultRestSeconds])).sorted(), id: \.self) {
                        Text(Format.restLength($0)).tag($0)
                    }
                }
            }
            Section {
                Toggle("Daily check for each injury", isOn: profile(\.dailyCheckIn))
                if model.profile.dailyCheckIn {
                    Picker("Daily check at", selection: Binding(
                        get: { min(11, max(5, model.profile.morningHour)) },
                        set: { hour in var p = model.profile; p.morningHour = hour; model.profile = p })) {
                        ForEach(5...11, id: \.self) { hour in
                            Text(Calendar.current.date(from: DateComponents(hour: hour))
                                .map { $0.formatted(date: .omitted, time: .shortened) } ?? "\(hour):00").tag(hour)
                        }
                    }
                }
                Toggle("Ask how hard each session was", isOn: profile(\.askEffort))
            } header: {
                Text("Check-ins")
            } footer: {
                Text("The daily check gives each injury a morning baseline.")
            }
            Section("Connections") {
                NavigationLink { AppleHealthView() } label: {
                    ConnectionRow(title: "Apple Health", systemImage: "heart.fill", tint: .pink) { ConnectionStatus.health(log, now: $0) }
                }
                .accessibilityIdentifier("connection-health")
                NavigationLink { GarminView() } label: {
                    ConnectionRow(title: "Garmin", systemImage: "applewatch", tint: .blue) { ConnectionStatus.garmin(log, now: $0) }
                }
                .accessibilityIdentifier("connection-garmin")
                NavigationLink { MacSyncView() } label: {
                    ConnectionRow(title: "Mac sync", systemImage: "laptopcomputer", tint: .gray) { ConnectionStatus.mac(sync, now: $0) }
                }
                .accessibilityIdentifier("connection-mac")
            }
            Section {
                NavigationLink {
                    RecentlyDeletedView()
                } label: {
                    LabeledContent("Recently deleted", value: deletedCount == 0 ? "None" : Format.count(deletedCount, "workout"))
                }
                NavigationLink { HevyImportView() } label: {
                    ConnectionRow(title: "Hevy import", systemImage: "square.and.arrow.down", tint: .indigo) {
                        ConnectionStatus.hevy(imported: hevyImported, now: $0)
                    }
                }
                .accessibilityIdentifier("connection-hevy")
                ShareLink(item: ExportFile.spreadsheet(model), preview: SharePreview(ExportFile.Kind.csv.fileName)) {
                    Label("Export spreadsheet (CSV)", systemImage: "tablecells")
                }
                ShareLink(item: ExportFile.everything(model), preview: SharePreview(ExportFile.Kind.json.fileName)) {
                    Label("Export everything (JSON)", systemImage: "doc.text")
                }
                if model.unreadableCount > 0 {
                    Text("\(Format.count(model.unreadableCount, "record")) from a newer version of Rehabit: kept and exported, not shown.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Data")
            } footer: {
                Text("Rehabit describes training load and pain. It is not medical advice.")
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            deletedCount = model.recentlyDeleted.count
            hevyImported = HevyImportView.hasImported(model)
            log.checkGarmin()
            ExportFile.removeOld()
        }
    }

    /// A profile setting as a binding; the rest of the profile is kept.
    private func profile<T>(_ key: WritableKeyPath<Profile, T>) -> Binding<T> {
        Binding(get: { model.profile[keyPath: key] },
                set: { value in var p = model.profile; p[keyPath: key] = value; model.profile = p })
    }
}
