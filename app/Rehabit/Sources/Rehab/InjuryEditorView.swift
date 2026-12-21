import RehabitCore
import SwiftUI

/// A new injury, or one being edited (and deleted, with its readings counted first).
struct InjuryEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let injury: Injury?
    /// For a new injury made from a body part's readings: its tissue and side.
    var presetTissues: [String] = []
    var presetSide: Side? = nil
    @State private var label = ""
    /// Nil until the name says which side or the person picks one: never assumed.
    @State private var side: Side?
    /// Nil for a new injury until the person picks the day it began: never assumed to be today.
    @State private var onset: Date?
    @State private var pickingDate = false
    @State private var draftOnset = Date()
    @State private var precision: OnsetPrecision = .day
    @State private var tissues: Set<String> = []
    @State private var mechanism = ""
    @State private var notes = ""
    @State private var resolved = false
    @State private var sideChosen = false
    @State private var confirmingDelete = false

    var body: some View {
        let suggestion = model.library.suggestInjury(named: label)
        let suggested = suggestion.tissues.filter { !tissues.contains($0) }
        NavigationStack {
            Form {
                Section {
                    TextField("Name, such as Left pec strain", text: $label)
                        .onChange(of: label) { _, name in
                            // "Right rotator cuff" means the right side, until a side is picked by hand.
                            guard !sideChosen else { return }
                            side = model.library.suggestInjury(named: name).side
                        }
                    if !suggested.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Suggested")
                                .font(.caption).foregroundStyle(.secondary)
                            WrapStack(spacing: 8) {
                                ForEach(suggested, id: \.self) { id in
                                    let name = model.library.tissue(id)?.name ?? id
                                    Button {
                                        tissues.insert(id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "plus").imageScale(.small)
                                            Text(name)
                                        }
                                            .font(.subheadline)
                                            .lineLimit(1)
                                            .fixedSize()
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityLabel("Add suggested tissue \(name)")
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Side")
                        Picker("Side", selection: Binding(get: { side }, set: { side = $0; sideChosen = true })) {
                            Text("Left").tag(Side?.some(.left))
                            Text("Right").tag(Side?.some(.right))
                            Text("Both").tag(Side?.some(.both))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("Side")
                        if side == nil {
                            Text("Choose a side to save.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    onsetRow
                    Picker("Date is known to the", selection: $precision) {
                        ForEach(OnsetPrecision.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    TextField("How it happened", text: $mechanism, axis: .vertical)
                    TextField("Notes", text: $notes, axis: .vertical)
                    if injury != nil { Toggle("Resolved", isOn: $resolved) }
                }
                let regions = Dictionary(grouping: model.library.tissues, by: \.region)
                ForEach(regions.keys.sorted(), id: \.self) { region in
                    Section("Tissues · \(region)") {
                        ForEach(regions[region] ?? []) { tissue in
                            Button {
                                if tissues.contains(tissue.id) { tissues.remove(tissue.id) } else { tissues.insert(tissue.id) }
                            } label: {
                                HStack {
                                    Text(tissue.name).foregroundStyle(.primary)
                                    Spacer()
                                    if tissues.contains(tissue.id) { Image(systemName: "checkmark") }
                                }
                            }
                            .accessibilityAddTraits(tissues.contains(tissue.id) ? .isSelected : [])
                        }
                    }
                }
                if let injury {
                    Section {
                        Button("Delete injury", role: .destructive) { confirmingDelete = true }
                    }
                    .confirmationDialog(deleteTitle(injury), isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button(deleteButton(injury), role: .destructive) {
                            model.deleteInjury(id: injury.id)
                            dismiss()
                        }
                        Button("Mark resolved instead") { resolved = true }
                    } message: {
                        Text("This can't be undone. Marking it resolved keeps the history.")
                    }
                }
            }
            .navigationTitle(injury == nil ? "New injury" : "Edit injury")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(label.trimmingCharacters(in: .whitespaces).isEmpty || tissues.isEmpty || side == nil
                                  || onset == nil)
                }
            }
            .onAppear(perform: load)
        }
    }

    /// The day it began: picked on purpose for a new injury, kept for one being edited.
    @ViewBuilder private var onsetRow: some View {
        if let chosen = onset {
            DatePicker("Began", selection: Binding(get: { chosen }, set: { onset = $0 }),
                       in: ...Date(), displayedComponents: .date)
        } else if pickingDate {
            VStack(alignment: .leading, spacing: 6) {
                Text("When it began")
                DatePicker("When it began", selection: $draftOnset, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                Button {
                    onset = draftOnset
                    pickingDate = false
                } label: {
                    Text("Use \(Day(draftOnset).readable)").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Began")
                    Spacer()
                    Button("Pick the date") {
                        // The calendar opens below the name; the keyboard would cover it.
                        dismissKeyboard()
                        pickingDate = true
                    }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Pick the date it began")
                }
                Text("Roughly is fine.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// How many pain readings go with the injury, said before it is deleted:
    /// they are not kept anywhere once it is gone.
    private func readings(_ injury: Injury) -> Int { model.painHistory(for: injury).count }

    private func deleteTitle(_ injury: Injury) -> String {
        let n = readings(injury)
        return n == 0 ? "Delete \(injury.label)?" : "Delete \(injury.label) and its \(Format.count(n, "pain reading"))?"
    }

    private func deleteButton(_ injury: Injury) -> String {
        let n = readings(injury)
        return n == 0 ? "Delete injury" : "Delete injury and \(Format.count(n, "reading"))"
    }

    private func load() {
        guard let injury else {
            if tissues.isEmpty { tissues = Set(presetTissues) }
            if side == nil, let presetSide { side = presetSide; sideChosen = true }
            return
        }
        label = injury.label; side = injury.side; sideChosen = true; onset = injury.onset.start()
        precision = injury.onsetPrecision; tissues = Set(injury.tissues)
        mechanism = injury.mechanism; notes = injury.notes; resolved = !injury.isActive
    }

    private func save() {
        guard let side, let onset else { return }
        var record = injury ?? Injury(label: label, side: side, onset: Day(onset), tissues: [])
        record.label = label.trimmingCharacters(in: .whitespaces)
        record.side = side
        record.onset = Day(onset)
        record.onsetPrecision = precision
        record.tissues = tissues.sorted()
        record.mechanism = mechanism
        record.notes = notes
        record.resolvedOn = resolved ? (record.resolvedOn ?? Day(Date())) : nil
        model.save(record)
        dismiss()
    }
}
