import RehabitCore
import SwiftUI

/// The pain expected tomorrow morning for each injury this workout loads. Asked
/// before the first set only, optional, and folded away: it is kept beside
/// tomorrow's answer and is never read as one.
struct ExpectedPainSection: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        let injuries = model.expectablePain
        if !injuries.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $open) {
                    ForEach(injuries) { injury in
                        Picker(injury.label, selection: Binding(
                            get: { model.active?.expectedPain?[injury.id] },
                            set: { model.setExpectedPain($0, for: injury) })) {
                            Text("Not said").tag(Double?.none)
                            ForEach(Format.painSteps, id: \.self) { Text(Format.number($0)).tag(Double?.some($0)) }
                        }
                        .pickerStyle(.menu)
                    }
                    Text("Optional, and only before the first set. It is kept beside tomorrow's answer, to compare what you expected with what came.")
                        .font(.footnote).foregroundStyle(.secondary)
                } label: {
                    let said = injuries.filter { model.active?.expectedPain?[$0.id] != nil }.count
                    HStack {
                        Label("Pain you expect tomorrow", systemImage: "sunrise")
                        Spacer()
                        if said > 0 { Text("\(said) of \(injuries.count)").foregroundStyle(.secondary).monospacedDigit() }
                    }
                    .font(.subheadline)
                }
                .accessibilityIdentifier("expected-pain")
            }
        }
    }
}
