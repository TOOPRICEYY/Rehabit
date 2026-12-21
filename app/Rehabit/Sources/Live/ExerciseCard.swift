import RehabitCore
import SwiftUI
import UIKit

// MARK: - Exercise card

/// Every set of one exercise: a header with the side mode and the card menu,
/// a line per round, and the advice and last session underneath.
struct ExerciseCard: View {
    @Environment(AppModel.self) private var model
    let block: ExerciseBlock
    let isFirst: Bool
    let isLast: Bool
    let onReplace: () -> Void
    @State private var confirmingRemove = false
    @State private var askingWhichSide = false
    /// A set with something logged in it, waiting for the person to confirm its deletion.
    @State private var deletingRound: SetRound?
    /// One side only was chosen while the other side has sets logged.
    @State private var droppingSide: SideMode?
    @State private var showingHistory = false
    @State private var confirmingLink = false
    @State private var pickingSuperset = false
    @State private var editingExerciseNote = false
    @State private var exerciseNoteText = ""
    @State private var reordering = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var mode: SideMode { block.mode }
    private var injured: Set<Side> { model.injuredSides(of: block.exercise) }
    private var sample: WorkoutSet? { block.sample }

    var body: some View {
        Section {
            if mode == .perSide { columnHeader }
            let rounds = block.rounds
            ForEach(rounds) { round in
                RoundRow(round: round, number: number(of: round, in: rounds), mode: mode, injured: injured)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        // Not the destructive role: that removes the row before the person confirms.
                        Button("Delete", systemImage: "trash") {
                            if round.members.allSatisfy(\.isBlank) { model.remove(round) } else { deletingRound = round }
                        }
                        .tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(round) }
                            .tint(.accentColor)
                    }
            }
            Button {
                model.addRound(to: block)
            } label: {
                Label(mode == .perSide ? "Add set, both sides" : "Add set", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
            }
        } header: {
            header
        } footer: {
            footer
        }
        .sheet(isPresented: $showingHistory) {
            NavigationStack {
                ExerciseHistoryView(exercise: block.exercise)
                    .toolbar { Button("Done") { showingHistory = false } }
            }
        }
        .confirmationDialog(linkWarning, isPresented: $confirmingLink, titleVisibility: .visible) {
            Button("Link anyway") { linkEverything() }
        } message: {
            Text("While linked, a change on either side is copied to the other until that side is marked done, overwriting its numbers. Unlinking does not bring them back.")
        }
        .confirmationDialog("Remove \(block.exercise) and its \(block.sets.count) sets?",
                            isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove exercise", role: .destructive) { model.removeExercise(block.exercise) }
        }
        .confirmationDialog("Delete this set?", isPresented: Binding(get: { deletingRound != nil }, set: { if !$0 { deletingRound = nil } }),
                            titleVisibility: .visible, presenting: deletingRound) { round in
            Button("Delete set", role: .destructive) { model.remove(round); deletingRound = nil }
        } message: { _ in
            Text("Its numbers, pain and notes go too.")
        }
        .confirmationDialog(droppingSide == .leftOnly ? "Keep the left side only?" : "Keep the right side only?",
                            isPresented: Binding(get: { droppingSide != nil }, set: { if !$0 { droppingSide = nil } }),
                            titleVisibility: .visible, presenting: droppingSide) { side in
            Button(side == .leftOnly ? "Remove the right side's sets" : "Remove the left side's sets", role: .destructive) {
                model.setSideMode(side, for: block.exercise); droppingSide = nil
            }
        } message: { _ in
            Text("The other side's numbers, pain and notes are removed.")
        }
        .confirmationDialog("Left and right differ", isPresented: $askingWhichSide, titleVisibility: .visible) {
            Button("Keep the left side's sets") { model.setSideMode(.together, for: block.exercise, keep: .left) }
            Button("Keep the right side's sets") { model.setSideMode(.together, for: block.exercise, keep: .right) }
        } message: {
            Text("Logging both sides together keeps one set per line. The other side's numbers, pain and notes are removed.")
        }
    }

    /// Warm-ups are marked W; working sets are counted from 1.
    private func number(of round: SetRound, in rounds: [SetRound]) -> Int {
        rounds.prefix(round.index + 1).filter { !$0.isWarmup }.count
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(block.exercise)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .label))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Menu {
                    cardMenu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 30)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                .accessibilityLabel("Options for \(block.exercise)")
            }
            let note = model.exerciseNote(for: block.exercise)
            if !note.isEmpty {
                Label(note, systemImage: "note.text")
                    .font(.footnote).italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if let group = model.superset(of: block.exercise) {
                Label("Superset with \(group.filter { $0 != block.exercise }.joined(separator: ", "))",
                      systemImage: "rectangle.stack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(supersetColor(group))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(supersetColor(group).opacity(0.14), in: Capsule())
            }
            HStack(spacing: 8) {
                sideSwitch
                Text(loadDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .textCase(nil)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.top, 6)
        // On the header view: a sheet attached to a list section may not show.
        .sheet(isPresented: $pickingSuperset) { SupersetPicker(exercise: block.exercise) }
        .alert("Note for \(block.exercise)", isPresented: $editingExerciseNote) {
            TextField("Seat 4, slow on the way down", text: $exerciseNoteText)
            Button("Save") { model.setExerciseNote(exerciseNoteText, for: block.exercise) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Kept with the exercise and shown each time you do it.")
        }
        .sheet(isPresented: $reordering) { ReorderExercises() }
        .contentShape(Rectangle())
        .contextMenu { cardMenu }
    }

    /// One colour per superset, the same on every card in it.
    private func supersetColor(_ group: [String]) -> Color {
        let colors: [Color] = [.teal, .indigo, .pink, .mint, .brown]
        let index = (model.active?.supersets ?? []).firstIndex(of: group) ?? 0
        return colors[index % colors.count]
    }

    /// How the sides are logged: together, each side, or one side only.
    private var sideSwitch: some View {
        Menu {
            Picker("Sides", selection: Binding(get: { mode }, set: change(to:))) {
                Label("Both together", systemImage: "arrow.left.and.right").tag(SideMode.together)
                Label("Each side separately", systemImage: "rectangle.split.2x1").tag(SideMode.perSide)
                Label("Left side only", systemImage: "l.square").tag(SideMode.leftOnly)
                Label("Right side only", systemImage: "r.square").tag(SideMode.rightOnly)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mode == .together ? "arrow.left.and.right" : "rectangle.split.2x1")
                Text(sideName)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(mode == .together ? Color(.tertiarySystemFill) : Color.accentColor.opacity(0.18), in: Capsule())
            .foregroundStyle(mode == .together ? Color.primary : Color.accentColor)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sides: \(sideName)")
        .accessibilityHint("Choose how the sides are logged")
    }

    private var sideName: String {
        switch mode {
        case .together: return "Together"
        case .perSide: return "Each side"
        case .leftOnly: return "Left only"
        case .rightOnly: return "Right only"
        }
    }

    private var loadDescription: String {
        guard let s = sample else { return "" }
        let unit = s.loadUnit.rawValue
        let what: String
        switch s.convention {
        case .perHand: what = "\(unit) per hand"
        case .total: what = "\(unit) total"
        case .bodyweight: what = "body weight"
        case .bodyweightPlus: what = "\(unit) added to body weight"
        case .bodyweightMinus: what = "\(unit) of assistance taken off body weight"
        }
        return s.kind == .hold ? "\(what) · holds in seconds" : what
    }

    private func change(to newMode: SideMode) {
        if newMode == .together, mode == .perSide, model.mergeLosesData(block.exercise) {
            askingWhichSide = true
        } else if mode == .perSide, newMode == .leftOnly || newMode == .rightOnly,
                  block.sets.contains(where: { $0.side == (newMode == .leftOnly ? .right : .left) && !$0.isBlank }) {
            droppingSide = newMode
        } else {
            model.setSideMode(newMode, for: block.exercise)
        }
    }

    // MARK: Card menu

    @ViewBuilder private var cardMenu: some View {
        Section {
            Menu {
                Picker("Load means", selection: allSets(\.convention)) {
                    Text("Per hand (one dumbbell)").tag(LoadConvention.perHand)
                    Text("Total (bar or stack)").tag(LoadConvention.total)
                    Text("Body weight").tag(LoadConvention.bodyweight)
                    Text("Body weight plus added").tag(LoadConvention.bodyweightPlus)
                    Text("Body weight less assistance").tag(LoadConvention.bodyweightMinus)
                }
            } label: {
                Label("Load means: \(conventionName)", systemImage: "scalemass")
            }
            Menu {
                let current = sample?.loadUnit ?? model.profile.unit
                ForEach(WeightUnit.allCases.filter { $0 != current }, id: \.self) { unit in
                    Button("Convert to \(unit.rawValue), rounded to \(unit == .lb ? "whole pounds" : "half kilograms")") {
                        model.setUnit(unit, for: block.exercise, converting: true, rounding: true)
                    }
                    Button("Convert to \(unit.rawValue), exact") { model.setUnit(unit, for: block.exercise) }
                    Button("Numbers were already in \(unit.rawValue)") {
                        model.setUnit(unit, for: block.exercise, converting: false)
                    }
                }
            } label: {
                Label("Unit: \(sample?.loadUnit.rawValue ?? model.profile.unit.rawValue)", systemImage: "ruler")
            }
            Menu {
                let own = model.profile.restSeconds[block.exercise.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
                Button { model.setRest(nil, for: block.exercise) } label: {
                    Label("Default (\(Format.restLength(model.profile.defaultRestSeconds)))",
                          systemImage: own == nil ? "checkmark" : "")
                }
                ForEach([0, 30, 45, 60, 90, 120, 150, 180, 240, 300], id: \.self) { seconds in
                    Button { model.setRest(seconds, for: block.exercise) } label: {
                        Label(Format.restLength(seconds), systemImage: own == seconds ? "checkmark" : "")
                    }
                }
            } label: {
                Label("Rest for this exercise: \(Format.restLength(model.restSeconds(for: block.exercise)))", systemImage: "timer")
            }
            Picker(selection: allSets(\.kind)) {
                Text("Reps").tag(SetKind.reps)
                Text("Isometric holds").tag(SetKind.hold)
            } label: {
                Label("Sets are", systemImage: "timer")
            }
            .pickerStyle(.menu)
        }
        Section {
            Button {
                model.addWarmupRound(to: block)
            } label: {
                Label("Add warm-up set", systemImage: "flame")
            }
            Button { showingHistory = true } label: {
                Label("History and records", systemImage: "chart.xyaxis.line")
            }
            Button {
                exerciseNoteText = model.exerciseNote(for: block.exercise)
                editingExerciseNote = true
            } label: {
                Label(model.exerciseNote(for: block.exercise).isEmpty ? "Note for this exercise…" : "Edit the note for this exercise…",
                      systemImage: "note.text")
            }
            if let group = model.superset(of: block.exercise) {
                Button { model.removeFromSuperset(block.exercise) } label: {
                    Label("Remove from superset (\(group.filter { $0 != block.exercise }.joined(separator: ", ")))",
                          systemImage: "rectangle.stack.badge.minus")
                }
            }
            if model.activeBlocks.count > 1 {
                Button { pickingSuperset = true } label: { Label("Superset with…", systemImage: "rectangle.stack.badge.plus") }
                Button { reordering = true } label: { Label("Reorder exercises…", systemImage: "arrow.up.arrow.down") }
            }
            Button(action: onReplace) {
                Label("Replace exercise…", systemImage: "arrow.triangle.2.circlepath")
            }
            Button(role: .destructive) {
                confirmingRemove = true
            } label: {
                Label("Remove exercise…", systemImage: "trash")
            }
        }
    }

    private var conventionName: String {
        switch sample?.convention ?? .total {
        case .perHand: return "per hand"
        case .total: return "total"
        case .bodyweight: return "body weight"
        case .bodyweightPlus: return "body weight plus"
        case .bodyweightMinus: return "body weight less assistance"
        }
    }

    /// A binding that reads the first set and writes every set of the exercise.
    private func allSets<Value: Hashable>(_ path: WritableKeyPath<WorkoutSet, Value>) -> Binding<Value> {
        Binding(get: { sample?[keyPath: path] ?? WorkoutSet.placeholder[keyPath: path] },
                set: { value in model.updateAll(of: block.exercise) { $0[keyPath: path] = value } })
    }

    // MARK: Columns and footer

    private var linkWarning: String {
        if injured.first == .right {
            return "The right side is injured. Linked, a change to the healthy left is copied onto the injured right."
        }
        return "The left side is injured. Linked, a change to the healthy right is copied onto the injured left."
    }

    /// Linking an exercise that loads a one-sided injury asks first: it would
    /// copy one side's load onto the other.
    private func requestLink(_ on: Bool) {
        if on && injured.count == 1 { confirmingLink = true } else {
            if !on { model.setLinkCountsOnly(false, for: block.exercise) }
            model.setLinked(on, for: block.exercise)
        }
    }

    private var linkChoice: LinkChoice {
        guard model.isLinked(block.exercise) else { return .separate }
        return model.linksCountsOnly(block.exercise) ? .countsOnly : .everything
    }

    /// Reps only copies no weight, so it needs no warning about an injured side.
    private func choose(link: LinkChoice) {
        switch link {
        case .separate: requestLink(false)
        case .countsOnly: model.setLinkCountsOnly(true, for: block.exercise)
        case .everything:
            if injured.count == 1 { confirmingLink = true } else { linkEverything() }
        }
    }

    private func linkEverything() {
        model.setLinkCountsOnly(false, for: block.exercise)
        model.setLinked(true, for: block.exercise)
    }

    /// Whether the right follows the left, and which side is injured.
    private var columnHeader: some View {
        let linked = model.isLinked(block.exercise)
        return HStack(spacing: 8) {
            Menu {
                Picker("Link the two sides", selection: Binding(get: { linkChoice }, set: choose(link:))) {
                    ForEach(LinkChoice.allCases, id: \.self) { choice in
                        Label(choice.title, systemImage: choice.icon).tag(choice)
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: linked ? "link" : "link.badge.plus")
                    Text(linkChoice.short)
                }
                .lineLimit(1)
                .font(.caption.weight(.semibold))
                .foregroundStyle(linked ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(linked ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemFill), in: Capsule())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(linkChoice.short)
            .accessibilityHint("Choose whether a change on one side is copied to the other until that side is marked done")
            if injured.count == 1, let side = injured.first {
                Label("\(Format.side(side)) injured", systemImage: "bandage.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .listRowSeparator(.hidden, edges: .bottom)
    }

    private func icon(_ kind: Advice.Kind) -> String {
        switch kind {
        case .injuredTissue: "bandage"
        case .painClimb: "waveform.path.ecg"
        default: "info.circle"
        }
    }

    @ViewBuilder private var footer: some View {
        // What each side's load is compared with comes first, whatever its size:
        // it is there while the weight is still being chosen. All of it is
        // stated, in one plain colour: the choice is not the app's.
        let steps = model.loadSteps(for: block)
        let advice = model.advice(for: block).filter { $0.kind != .intensityJump && $0.kind != .firstTime }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(steps) { line in
                if let text = line.text {
                    Label(text, systemImage: line.isStep ? "arrow.up.right" : "equal")
                        .foregroundStyle(line.isStep ? Color.primary : Color.secondary)
                        .accessibilityIdentifier("load-step-\(line.side.rawValue)")
                }
            }
            ForEach(advice, id: \.detail) { item in
                Label(item.detail, systemImage: icon(item.kind))
                    .foregroundStyle(item.kind == .painClimb ? Color.primary : Color.secondary)
            }
            ForEach(mode.sides, id: \.self) { side in
                PreviousSetsNote(exercise: block.exercise, side: side, showSide: mode == .perSide)
            }
        }
        .font(.footnote)
    }
}

extension WorkoutSet {
    /// Default values for a binding whose exercise has no sets left.
    static let placeholder = WorkoutSet(workout: Workout(), position: 0, exercise: "", pattern: nil)
}

/// What was done last time for this exercise and side.
struct PreviousSetsNote: View {
    @Environment(AppModel.self) private var model
    let exercise: String
    let side: Side
    var showSide = false

    var body: some View {
        let previous = model.previousSets(exercise: exercise, side: side)
        if let first = previous.first {
            let sets = previous.map(Format.short).joined(separator: ", ")
            Text("Last time\(showSide ? ", \(Format.side(side).lowercased())" : "") (\(first.workoutDay.readable)): \(sets)")
        }
    }
}
/// How the left and right of a per-side exercise follow each other.
enum LinkChoice: CaseIterable {
    case separate, everything, countsOnly

    var title: String {
        switch self {
        case .separate: "Keep sides separate"
        case .everything: "Link reps and weight"
        case .countsOnly: "Link reps only"
        }
    }

    var short: String {
        switch self {
        case .separate: "Sides separate"
        case .everything: "Sides linked"
        case .countsOnly: "Reps linked"
        }
    }

    var icon: String {
        switch self {
        case .separate: "rectangle.split.2x1"
        case .everything: "link"
        case .countsOnly: "number"
        }
    }
}
