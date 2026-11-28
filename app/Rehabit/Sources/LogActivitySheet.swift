import RehabitCore
import SwiftUI

/// A session with no sets that no watch recorded, such as an evening of
/// pickleball: what it was, when, and how long. With Apple Health connected,
/// the steps and heart rate inside that window are filled in from it.
struct LogActivitySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = ""
    @State private var name = ""
    @State private var start = Date().addingTimeInterval(-3600)
    @State private var minutes: Double? = 60
    @State private var averageHR: Double?
    @State private var steps: Double?
    /// Typed by hand: Apple Health no longer fills it in.
    @State private var hrTyped = false
    @State private var stepsTyped = false
    @State private var filled = false

    private var title: String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? (model.activityKinds.first { $0.id == kind }?.name ?? "Activity") : typed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        Text("Choose").tag("")
                        ForEach(model.activityKinds, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .accessibilityIdentifier("log-activity-kind")
                    TextField("Name (optional)", text: $name)
                }
                Section {
                    DatePicker("Started", selection: $start, in: ...Date())
                    HStack {
                        Text("Minutes")
                        Spacer()
                        NumberField(title: "min", value: $minutes, width: 70, decimal: false)
                            .accessibilityLabel("Minutes")
                    }
                    LabeledContent("Ends", value: end.formatted(date: .omitted, time: .shortened))
                        .accessibilityIdentifier("log-activity-end")
                    if endsInFuture {
                        note("Ends after now. Start it earlier or make it shorter.", id: "log-activity-future")
                    }
                }
                Section {
                    HStack {
                        Text("Average heart rate")
                        Spacer()
                        NumberField(title: "Optional", value: typed($averageHR, $hrTyped), width: 90, decimal: false)
                            .accessibilityLabel("Average heart rate")
                    }
                    if hrImplausible {
                        note("A heart rate is between 30 and 230.", id: "log-activity-hr-note")
                    }
                    HStack {
                        Text("Steps")
                        Spacer()
                        NumberField(title: "Optional", value: typed($steps, $stepsTyped), width: 90, decimal: false)
                            .accessibilityLabel("Steps")
                    }
                    if stepsImplausible {
                        note("More than \(Self.stepsPerMinute) steps a minute. Check the steps or the minutes.",
                             id: "log-activity-steps-note")
                    }
                } footer: {
                    if filled { Text("Filled in from Apple Health.") }
                }
            }
            .keyboardDoneButton()
            .navigationTitle("Log an activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!canSave)
                }
            }
            .task(id: "\(start.timeIntervalSince1970)-\(minutes ?? 0)") { await fill() }
        }
    }

    /// Faster than a sprint cadence for a whole session is a typing slip.
    static let stepsPerMinute = 220

    private var end: Date { start.addingTimeInterval((minutes ?? 0) * 60) }
    /// A minute of slack, for a session that ends as it is logged.
    private var endsInFuture: Bool { end > Date().addingTimeInterval(60) }
    private var hrImplausible: Bool { averageHR.map { $0 < 30 || $0 > 230 } ?? false }
    private var stepsImplausible: Bool {
        guard let steps, let minutes, minutes > 0 else { return false }
        return steps > minutes * Double(Self.stepsPerMinute)
    }
    private var canSave: Bool {
        !kind.isEmpty && (minutes ?? 0) > 0 && !endsInFuture && !hrImplausible && !stepsImplausible
    }

    private func note(_ text: String, id: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(Palette.warning)
            .accessibilityIdentifier(id)
    }

    /// A field's binding that remembers the person typed in it.
    private func typed(_ value: Binding<Double?>, _ flag: Binding<Bool>) -> Binding<Double?> {
        Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; flag.wrappedValue = true })
    }

    /// Steps and heart rate from Apple Health inside the window, when connected.
    /// A changed window replaces what was filled in before; a number typed by
    /// hand is kept. A slower reading for an older window is dropped.
    private func fill() async {
        guard AutoRefresh.healthConnected, !Demo.isRunning, let minutes, minutes > 0 else { return }
        let source = HealthKitSource()
        guard !(await source.needsPermission(for: HealthKitSource.activityTypes)) else { return }
        let window = await source.window(from: start, to: start.addingTimeInterval(minutes * 60))
        guard !Task.isCancelled else { return }
        if !hrTyped { averageHR = window.averageHR?.rounded() }
        if !stepsTyped { steps = window.steps?.rounded() }
        filled = (!hrTyped && window.averageHR != nil) || (!stepsTyped && window.steps != nil)
    }

    private func save() {
        let length = (minutes ?? 0) * 60
        var summary = ActivitySummary(type: kind, averageHeartRate: averageHR, steps: steps)
        summary.countsAs = kind
        model.importWorkouts([ImportedWorkout(sourceID: UUID().uuidString, title: title, start: start,
                                              end: start.addingTimeInterval(length), activity: summary)],
                             source: "manual", inferSide: false)
        dismiss()
    }
}
