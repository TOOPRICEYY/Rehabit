import RehabitCore
import SwiftUI
import UniformTypeIdentifiers

/// Importing a Hevy export. How to get the file is shown until the first import.
struct HevyImportView: View {
    @Environment(AppModel.self) private var model
    @State private var picking = false
    @State private var result = ""
    @State private var imported = false

    private static let lastImportKey = "hevy-last-import"
    static var lastImport: Date? { UserDefaults.standard.object(forKey: lastImportKey) as? Date }

    /// True once anything from Hevy is here, imported before this page kept a date.
    static func hasImported(_ model: AppModel) -> Bool {
        lastImport != nil || model.workouts.contains { $0.id.hasPrefix(HevyCSV.source + ":") }
    }

    var body: some View {
        Form {
            if !imported {
                Section("In Hevy") {
                    step(1, "Open Profile, then Settings, then Export & Import Data.")
                    step(2, "Export your workouts.")
                    step(3, "Choose that file here.")
                }
            }
            Section {
                Button("Choose a Hevy export…") { picking = true }
                if !result.isEmpty {
                    Text(result).font(.footnote).accessibilityIdentifier("hevy-result")
                }
            } footer: {
                Text("Importing the same file again adds nothing.")
            }
        }
        .navigationTitle("Hevy import")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { imported = Self.hasImported(model) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { picked in
            result = importFile(picked)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle.fill").foregroundStyle(Color.accentColor)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(number): \(text)")
    }

    private func importFile(_ picked: Result<URL, Error>) -> String {
        do {
            let url = try picked.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let summary = model.importWorkouts(try HevyCSV.parse(text), source: HevyCSV.source)
            if let error = model.lastError { return error }
            UserDefaults.standard.set(Date(), forKey: Self.lastImportKey)
            return Self.describe(summary)
        } catch {
            return String(describing: error)
        }
    }

    /// What an import added, in a sentence or two.
    static func describe(_ summary: ImportSummary) -> String {
        var text = "\(Format.count(summary.workoutsAdded, "workout")) (\(Format.count(summary.setsAdded, "set"))) added."
        if summary.workoutsSkipped > 0 { text += " \(summary.workoutsSkipped) were already here." }
        if summary.sidesInferred > 0 { text += " \(summary.sidesInferred) sets were given a side from a note or an injury." }
        if !summary.unmapped.isEmpty {
            text += " Not counted toward load (exercise not recognised): " + summary.unmapped.joined(separator: ", ") + "."
        }
        return text
    }
}
