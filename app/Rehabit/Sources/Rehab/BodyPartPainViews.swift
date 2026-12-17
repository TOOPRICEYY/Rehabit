import RehabitCore
import SwiftUI

/// A tissue and side chosen for a pain reading with no injury logged for it.
struct BodyPartChoice: Identifiable, Hashable {
    let tissue: String
    let side: Side
    var id: String { PainCheck.bodyPartKey(tissue: tissue, side: side) }

    func title(_ library: Library) -> String {
        let name = library.tissue(tissue)?.name ?? tissue
        return side == .both ? "\(name), both sides" : "\(Format.side(side)) \(name.lowercased())"
    }
}

/// Every tissue in the library by region, with a side, for "Record uninjured body part".
struct BodyPartPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onPick: (BodyPartChoice) -> Void
    @State private var side: Side = .left
    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let tissues = model.library.tissues.filter { query.isEmpty || $0.name.lowercased().contains(query) }
        let regions = Dictionary(grouping: tissues, by: \.region)
        NavigationStack {
            List {
                Section {
                    Picker("Side", selection: $side) {
                        Text("Left").tag(Side.left)
                        Text("Right").tag(Side.right)
                        Text("Both").tag(Side.both)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("body-part-side")
                } header: {
                    Text("Side")
                }
                ForEach(regions.keys.sorted(), id: \.self) { region in
                    Section(region.capitalized) {
                        ForEach(regions[region] ?? []) { tissue in
                            Button {
                                onPick(BodyPartChoice(tissue: tissue.id, side: side))
                                dismiss()
                            } label: {
                                HStack {
                                    Text(tissue.name).foregroundStyle(.primary)
                                    Spacer()
                                    if !model.activeInjuries(covering: tissue.id, side: side).isEmpty {
                                        Image(systemName: "bandage").foregroundStyle(Palette.injury)
                                            .accessibilityLabel("Has an active injury")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Find a muscle or tendon")
            .navigationTitle("Body part")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// The Rehab tab's list of body parts with pain logged and no injury.
struct BodyPartsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let parts = model.bodyPartPain
        if !parts.isEmpty {
            DashboardCard(title: "Other body parts", systemImage: "figure.stand", tint: Palette.injury) {
                EmptyView()
            } content: {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(parts) { part in
                        NavigationLink {
                            BodyPartPainView(tissue: part.tissue, side: part.side)
                        } label: {
                            BodyPartRow(part: part)
                        }
                        .buttonStyle(.plain)
                        if part.id != parts.last?.id { Divider() }
                    }
                }
            }
        }
    }
}

private struct BodyPartRow: View {
    @Environment(AppModel.self) private var model
    let part: BodyPartPain

    var body: some View {
        let title = BodyPartChoice(tissue: part.tissue, side: part.side).title(model.library)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if let last = part.last, let pain = last.pain {
                    HStack(spacing: 4) {
                        Circle().fill(Palette.pain(pain)).frame(width: 8, height: 8)
                        Text("Pain \(Format.number(pain)) · \((last.answeredAt ?? last.dueAt).formatted(.relative(presentation: .named)))")
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(part.readings.count)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityLabel("\(part.readings.count) readings")
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One body part's readings, newest first, with Log pain and swipe to delete.
struct BodyPartPainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let tissue: String
    let side: Side
    @State private var logging = false
    @State private var adding = false

    var body: some View {
        let choice = BodyPartChoice(tissue: tissue, side: side)
        let readings = (model.bodyPartPain(tissue: tissue, side: side)?.readings ?? []).reversed()
        List {
            Section {
                Button { logging = true } label: {
                    // In a list the icon takes the accent colour unless told otherwise.
                    Label { Text("Log pain") } icon: {
                        Image(systemName: "waveform.path.ecg").foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.injury)
                .controlSize(.large)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section("Readings") {
                ForEach(Array(readings)) { check in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(Palette.pain(check.pain ?? 0)).frame(width: 10, height: 10)
                            Text("Pain \(Format.number(check.pain ?? 0))").font(.body.weight(.semibold))
                            if check.moment == .flare {
                                Label("Flare-up", systemImage: "bolt.fill").font(.footnote).foregroundStyle(.orange)
                            }
                            Spacer()
                            Text((check.answeredAt ?? check.dueAt).formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        let words = [check.painType?.rawValue, check.context, check.notes.isEmpty ? nil : check.notes]
                            .compactMap { $0 }
                        if !words.isEmpty {
                            Text(words.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .onDelete { offsets in
                    let list = Array(readings)
                    for i in offsets { model.deleteBodyPartReading(id: list[i].id) }
                }
            }
            Section {
                Button { adding = true } label: { Label("Turn into an injury", systemImage: "bandage") }
            } footer: {
                Text("Readings here stay with this body part. An injury gets its own questions after sessions that load it.")
            }
        }
        .navigationTitle(choice.title(model.library))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $logging) { LogPainSheet(bodyPart: choice) }
        .sheet(isPresented: $adding) { InjuryEditorView(injury: nil, presetTissues: [tissue], presetSide: side) }
        .onChange(of: readings.isEmpty) { _, empty in if empty { dismiss() } }
    }
}
