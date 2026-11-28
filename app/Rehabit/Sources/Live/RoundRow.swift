import RehabitCore
import SwiftUI
import UIKit

// MARK: - A round

/// One line: the set badge (also the set menu), then one cell, or a left and a
/// right cell side by side, stacked when they do not fit.
struct RoundRow: View {
    static let badgeSize: CGFloat = 34
    /// Two cells of load × reps fit side by side on the narrowest iPhone up to this text size.
    static func stacks(_ size: DynamicTypeSize) -> Bool { size > .large }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) var model
    let round: SetRound
    let number: Int
    let mode: SideMode
    let injured: Set<Side>
    @State var noteFor: WorkoutSet?
    @State var noteText = ""
    @State var editingTempo = false
    @State var tempoText = ""
    @State private var tempoRefused = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { model.cycleKind(round) } label: { badge }
                .accessibilityLabel(round.isWarmup ? "Warm-up set" : "Set \(number), \(kindName)")
                .accessibilityHint("Changes the kind of set: working, warm-up, drop set, to failure. Touch and hold the row for more.")
            if round.isPair {
                // Left above right, each with its own done mark within reach of a thumb.
                VStack(alignment: .leading, spacing: 10) {
                    cell(.left, label: "L")
                    cell(.right, label: "R")
                }
            } else if let both = round.both {
                SetCell(set: both, partner: nil, number: number, label: nil,
                        showPain: !injured.isEmpty)
            }
        }
        .padding(.vertical, 2)
        .buttonStyle(.borderless)
        .contextMenu { setMenu }
        // Done rounds look settled; planned ones stay plain.
        .listRowBackground(round.members.allSatisfy(\.isDone) && !round.members.isEmpty
                           ? Color.green.opacity(0.09) : Color(.secondarySystemGroupedBackground))
        .alert("Tempo", isPresented: $editingTempo) {
            TextField("3-1-1-0", text: $tempoText)
            Button("Save") {
                let typed = tempoText.trimmingCharacters(in: .whitespaces)
                if typed.isEmpty {
                    each { $0.tempo = nil }
                } else if let tempo = Tempo(typed) {
                    each { $0.tempo = tempo.text }
                } else {
                    tempoRefused = true
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Seconds down, held, up and at the top, such as 3-1-1-0. Leave empty for none.")
        }
        .alert("That tempo could not be read", isPresented: $tempoRefused) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Write four numbers of seconds with dashes, such as 3-1-1-0.")
        }
        .alert(noteFor.map { noteTitle($0) } ?? "Note", isPresented: Binding(get: { noteFor != nil }, set: { if !$0 { noteFor = nil } })) {
            TextField("Note", text: $noteText)
            Button("Save") {
                if var set = noteFor.flatMap({ s in model.activeSets.first { $0.id == s.id } }) {
                    set.notes = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    model.update(set)
                }
                noteFor = nil
            }
            Button("Cancel", role: .cancel) { noteFor = nil }
        }
    }

    private var tag: SetTag? { round.members.first?.tag }

    private var kindName: String {
        round.isWarmup ? "Warm-up" : tag?.label ?? "Working set"
    }

    /// W warm-up, D drop set, F to failure, else the set's number; each its own colour.
    private var badge: some View {
        let (text, color): (String, Color) = round.isWarmup ? ("W", .orange)
            : tag == .drop ? ("D", .purple) : tag == .failure ? ("F", .red) : ("\(number)", .primary)
        return Text(text)
            .font(.headline.monospacedDigit())
            .foregroundStyle(color)
            .frame(width: Self.badgeSize, height: Self.badgeSize)
            .background(color == .primary ? Color(.tertiarySystemFill) : color.opacity(0.15), in: Circle())
            .contentShape(Circle())
    }

    @ViewBuilder private func cell(_ side: Side, label: String?) -> some View {
        if let set = round.set(on: side) {
            SetCell(set: set, partner: round.set(on: side == .left ? .right : .left), number: number,
                    label: label, showPain: injured.contains(side))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Button {
                model.fillMissingSide(of: round)
            } label: {
                HStack(spacing: 4) {
                    if let label { Text(label).font(.caption.weight(.bold)) }
                    Image(systemName: "plus")
                    Text(Format.side(side))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            .accessibilityLabel("Add the \(Format.side(side).lowercased()) side of set \(number)")
        }
    }

    private func noteTitle(_ set: WorkoutSet) -> String {
        set.side == .both ? "Note for set \(number)" : "Note for set \(number), \(Format.side(set.side).lowercased())"
    }

    /// Applies a change to every set in the round.
    private func each(_ change: (inout WorkoutSet) -> Void) {
        for set in round.members {
            guard var current = model.activeSets.first(where: { $0.id == set.id }) else { continue }
            change(&current)
            model.update(current)
        }
    }
}
