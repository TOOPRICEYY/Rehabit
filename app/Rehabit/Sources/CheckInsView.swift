import RehabitCore
import SwiftUI

/// The pain questions due now, one card each, for Today, Rehab, an injury's
/// page and the Session done sheet. Each card saves itself; "All same as
/// last" answers every card that has a recent number to copy, and appears
/// only when two or more are due. A question skipped stays missing; it is
/// never filled in as zero.
struct CheckInCards: View {
    @Environment(AppModel.self) private var model
    /// Only this injury's questions. Nil for all of them.
    var injuryID: String? = nil
    /// Inside a List: each card is a row with no row background of its own.
    var inList = false

    var body: some View {
        let round = CheckInCards.ordered(model.checkInRound.filter { injuryID == nil || $0.injury.id == injuryID })
        let copyable = round.filter { $0.unchangedValue != nil }
        if round.count >= 2 && !copyable.isEmpty {
            Button {
                withAnimation { _ = model.answerUnchanged(copyable.map(\.check)) }
            } label: {
                Label(copyable.count == round.count ? "All same as last" : "Same as last for \(copyable.count)",
                      systemImage: "equal.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("all-same-as-last")
            .modifier(ListRow(inList: inList))
        }
        ForEach(round) { item in
            CheckInCard(item: item)
                .modifier(ListRow(inList: inList))
        }
    }

    /// The session's follow-ups first, then the daily checks.
    static func ordered(_ round: [CheckInItem]) -> [CheckInItem] {
        round.enumerated().sorted { a, b in
            let x = a.element.check.workoutID == nil ? 1 : 0, y = b.element.check.workoutID == nil ? 1 : 0
            return (x, a.offset) < (y, b.offset)
        }.map(\.element)
    }

    private struct ListRow: ViewModifier {
        let inList: Bool
        func body(content: Content) -> some View {
            if inList {
                content.listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                content
            }
        }
    }
}

/// One pain question: the injury, the moment it asks about, what came before
/// in one line, and the chips. "Same as last (N)" sits in the grid and saves
/// at once; a chosen number is saved with the card's Save button. Skip and a
/// note are in the ⋯ menu.
struct CheckInCard: View {
    @Environment(AppModel.self) private var model
    let item: CheckInItem
    @State private var pain: Double?
    @State private var type: PainType?
    @State private var notes = ""
    @State private var writingNote = false
    @State private var needsNumber = false
    @FocusState private var noteFocused: Bool

    var body: some View {
        let check = item.check
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Palette.injury)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.injury.label).font(.headline)
                    Text(momentText)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Palette.injury.opacity(0.15), in: Capsule())
                    if let context = contextLine {
                        Text(context).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Menu {
                    Button { writingNote = true; noteFocused = true } label: { Label("Add a note", systemImage: "note.text") }
                    Button { withAnimation { model.skip([check]) } } label: { Label("Skip", systemImage: "forward") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("More for \(item.injury.label)")
            }

            ChipGrid.pain($pain, extra: sameAsLast)
            if pain != nil {
                DisclosureGroup("How it feels") { ChipGrid.painType($type) }
                    .font(.subheadline)
            }
            if writingNote || !notes.isEmpty {
                TextField("Note", text: $notes, axis: .vertical)
                    .focused($noteFocused)
                    .textFieldStyle(.roundedBorder)
            }
            if needsNumber && pain == nil {
                Label("Nothing recent to copy: pick a number.", systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(Palette.warning)
            }
            if let pain {
                Button {
                    withAnimation { model.answer([(check: check, pain: pain, type: type, notes: notes)]) }
                } label: {
                    Text("Save \(Format.number(pain))").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityLabel("Save pain \(Format.number(pain)) for \(item.injury.label)")
                .accessibilityIdentifier("checkin-save")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("checkin-card")
        // A number chosen but not yet saved is kept when the sheet around it is closed with Done.
        .onReceive(NotificationCenter.default.publisher(for: CheckInCard.commitChosen)) { _ in
            if let pain, model.checkInRound.contains(where: { $0.check.id == item.check.id }) {
                model.answer([(check: item.check, pain: pain, type: type, notes: notes)])
            }
        }
    }

    /// Posted by a sheet's Done: every card with a number chosen saves it.
    static let commitChosen = Notification.Name("RehabitCommitChosenCheckIns")

    private var sameAsLast: ChipAction? {
        guard let same = item.unchangedValue else { return nil }
        return ChipAction(title: "Same as last (\(Format.number(same)))",
                          accessibilityLabel: "Same as last, \(Format.number(same))",
                          accessibilityIdentifier: "same-as-last") {
            withAnimation {
                needsNumber = !model.answerUnchanged([item.check]).isEmpty
            }
        }
    }

    /// "Right after · Lower B", "Lower B · next morning", or the moment alone.
    private var momentText: String {
        let check = item.check
        guard let id = check.workoutID, let title = model.workouts.first(where: { $0.id == id })?.title else {
            return check.moment.label
        }
        switch check.moment {
        case .afterSession: return "Right after · \(title)"
        case .evening: return "\(title) · evening"
        case .nextMorning: return "\(title) · next morning"
        case .hours24: return "\(title) · 24 h after"
        case .hours48: return "\(title) · 48 h after"
        default: return "\(title) · \(check.moment.label.lowercased())"
        }
    }

    /// "Last 2 · yesterday · during session 3 · flare 6 today".
    private var contextLine: String? {
        var parts: [String] = []
        if let last = item.last, let value = last.pain {
            parts.append("Last \(Format.number(value)) · \((last.answeredAt ?? last.dueAt).formatted(.relative(presentation: .named)))")
        }
        if let during = item.sessionPain { parts.append("during session \(Format.number(during))") }
        if let flare = model.painHistory(for: item.injury).last(where: {
            $0.moment == .flare && ($0.answeredAt ?? $0.dueAt) > Date().addingTimeInterval(-86_400)
        }), let value = flare.pain {
            parts.append("flare \(Format.number(value)) \((flare.answeredAt ?? flare.dueAt).formatted(.relative(presentation: .named)))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The due questions as a list, with sections above them (the Session done
/// sheet's summary and effort).
struct CheckInsList: View {
    @Environment(AppModel.self) private var model
    var header: AnyView? = nil
    /// Sections below the questions (the Session done sheet's effort).
    var footer: AnyView? = nil
    /// "No check-ins due", left out where other content fills the screen.
    var showsEmptyState = true

    var body: some View {
        List {
            if let header { header }
            if model.checkInRound.isEmpty && showsEmptyState {
                ContentUnavailableView("No check-ins due", systemImage: "checkmark.circle")
            }
            if !model.checkInRound.isEmpty {
                Section {
                    CheckInCards(inList: true)
                } header: {
                    Text("How does it feel?")
                }
            }
            if let footer { footer }
        }
    }
}

/// Pain felt now, outside any schedule, for one injury or several. A reading
/// is the injury's level now (a baseline the next session settles back to)
/// unless it is marked as a flare-up. "Record uninjured body part" adds any
/// tissue and side with no injury logged; those readings are kept apart from
/// every injury.
struct LogPainSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Opened from one injury's page: that injury comes first.
    var injuryID: String?
    /// Opened for a body part with no injury: it is listed from the start.
    var bodyPart: BodyPartChoice?
    @State private var pain: [String: Double] = [:]
    @State private var type: [String: PainType] = [:]
    @State private var parts: [BodyPartChoice] = []
    @State private var picking = false
    @State private var flare = false
    @State private var context = ""
    @State private var notes = ""
    @State private var showAll = false
    @State private var started = false

    var body: some View {
        let active = model.injuries.filter(\.isActive)
            .filter { (injuryID == nil && bodyPart == nil) || showAll || $0.id == injuryID }
            .sorted { ($0.id == injuryID ? 0 : 1) < ($1.id == injuryID ? 0 : 1) }
        NavigationStack {
            List {
                ForEach(active) { injury in
                    Section {
                        ChipGrid.pain(Binding(get: { pain[injury.id] }, set: { pain[injury.id] = $0 }))
                        if pain[injury.id] != nil {
                            DisclosureGroup("How it feels") {
                                ChipGrid.painType(Binding(get: { type[injury.id] }, set: { type[injury.id] = $0 }))
                            }
                            .font(.subheadline)
                        }
                    } header: {
                        Text(injury.label).font(.headline).foregroundStyle(Color(uiColor: .label)).textCase(nil)
                    }
                }
                if !showAll && model.injuries.filter(\.isActive).count > active.count {
                    Button("Also log injuries") { showAll = true }
                }
                ForEach(parts) { part in
                    Section {
                        ChipGrid.pain(Binding(get: { pain[part.id] }, set: { pain[part.id] = $0 }))
                        if pain[part.id] != nil {
                            DisclosureGroup("How it feels") {
                                ChipGrid.painType(Binding(get: { type[part.id] }, set: { type[part.id] = $0 }))
                            }
                            .font(.subheadline)
                        }
                    } header: {
                        HStack {
                            Text(part.title(model.library)).font(.headline).foregroundStyle(Color(uiColor: .label))
                                .textCase(nil)
                            Spacer()
                            Button {
                                parts.removeAll { $0 == part }
                                pain[part.id] = nil; type[part.id] = nil
                            } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .accessibilityLabel("Remove \(part.title(model.library))")
                        }
                    } footer: {
                        if let covering = model.activeInjuries(covering: part.tissue, side: part.side).first {
                            Text("\(covering.label) already covers this. A reading here is kept apart from it.")
                        }
                    }
                }
                Section {
                    Button { picking = true } label: {
                        Label("Record uninjured body part", systemImage: "plus.circle")
                    }
                    .accessibilityIdentifier("record-uninjured-body-part")
                } footer: {
                    if active.isEmpty && parts.isEmpty {
                        Text("Pain in any tissue, with no injury logged for it.")
                    }
                }
                if !active.isEmpty || !parts.isEmpty {
                    Section {
                        Toggle(isOn: $flare) { Label("Flare-up", systemImage: "bolt.fill") }
                        TextField("What was going on? (stairs, woke up with it)", text: $context)
                        TextField("Notes (optional)", text: $notes, axis: .vertical)
                    }
                }
            }
            .navigationTitle("Log pain")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(active) }
                        .fontWeight(.semibold)
                        .disabled(pain.isEmpty)
                }
            }
            .sheet(isPresented: $picking) {
                BodyPartPicker { choice in
                    if !parts.contains(choice) { parts.append(choice) }
                }
            }
            .onAppear {
                guard !started else { return }
                started = true
                if let bodyPart { parts = [bodyPart] }
            }
        }
    }

    private func save(_ shown: [Injury]) {
        let readings = shown.compactMap { injury -> (injury: Injury, pain: Double, type: PainType?)? in
            pain[injury.id].map { (injury, $0, type[injury.id]) }
        }
        if flare {
            model.logPain(readings, context: context, notes: notes)
        } else {
            // A reading outside a session is the level the next one settles back to.
            let said = [context, notes].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            for reading in readings {
                model.logBaseline(injury: reading.injury, pain: reading.pain, type: reading.type,
                                  notes: said.joined(separator: "\n"))
            }
        }
        for part in parts {
            guard let value = pain[part.id] else { continue }
            model.logBodyPartPain(tissue: part.tissue, side: part.side, pain: value, type: type[part.id], flare: flare,
                                  context: context, notes: notes)
        }
        dismiss()
    }
}
