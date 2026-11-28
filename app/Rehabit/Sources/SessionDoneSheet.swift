import RehabitCore
import SwiftUI

/// One sheet after Finish: what the session was, the pain questions due now
/// (first, while it is fresh), and how hard it was. Whatever is left
/// unanswered stays missing; nothing is filled in as zero.
struct SessionDoneSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workout: Workout
    @State private var effort: Double?

    var body: some View {
        NavigationStack {
            // Pain first, while it is fresh, then how hard it was.
            CheckInsList(header: AnyView(summary), footer: AnyView(effortSection), showsEmptyState: false)
                .navigationTitle("Session done")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            // A pain number chosen but not saved on its card is kept too.
                            NotificationCenter.default.post(name: CheckInCard.commitChosen, object: nil)
                            if effort != nil { model.setEffort(effort, for: workout) }
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("session-done")
                    }
                }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private var summary: some View {
        let sets = model.sets(of: workout).filter { !$0.isBlank }
        let working = sets.filter { !$0.isWarmup }
        let records = sets.flatMap { model.recordsBroken(by: $0) }.count
        let minutes = workout.minutes.map { Format.duration(minutes: $0) } ?? "–"
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(workout.title).font(.title2.bold())
                StatRow(tiles: [(minutes, "time"),
                                ("\(working.count)", working.count == 1 ? "working set" : "working sets"),
                                ("\(Set(sets.map(\.exercise)).count)", "exercises")]
                        + (records > 0 ? [("\(records)", records == 1 ? "record" : "records")] : []))
            }
            .padding(.vertical, 4)
            // Which records, not only how many.
            ForEach(Array(Set(sets.filter { !model.recordsBroken(by: $0).isEmpty }.map(\.exercise))).sorted(), id: \.self) { exercise in
                let kinds = Set(sets.filter { $0.exercise == exercise }.flatMap { model.recordsBroken(by: $0) })
                Label("\(exercise): \(kinds.map(Self.recordName).sorted().joined(separator: ", "))", systemImage: "trophy")
                    .font(.subheadline)
            }
        }
    }

    static func recordName(_ kind: RecordKind) -> String {
        switch kind {
        case .heaviestLoad: "heaviest"
        case .bestE1RM: "best estimated max"
        case .mostRepsAtLoad: "most reps at a weight"
        case .longestHoldAtLoad: "longest hold"
        }
    }

    @ViewBuilder private var effortSection: some View {
        if model.profile.askEffort {
            Section {
                EffortWholeChips(value: $effort)
                HStack {
                    Text("easy"); Spacer(); Text("max")
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            } header: {
                Text("How hard was it?")
            }
        }
    }
}

/// Effort 0 to 10 in whole numbers, eleven chips. Tapping the chosen one clears it.
struct EffortWholeChips: View {
    @Binding var value: Double?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 4 : 6
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            ForEach(0...10, id: \.self) { step in
                let number = Double(step)
                let chosen = value == number
                Button { value = chosen ? nil : number } label: {
                    Text("\(step)")
                        .font(.body.monospacedDigit().weight(chosen ? .bold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(chosen ? Color.accentColor : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(chosen ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effort \(step)")
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
