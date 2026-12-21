import RehabitCore
import SwiftUI
import UIKit

extension RoundRow {
    // MARK: Set menu

    @ViewBuilder var setMenu: some View {
        Section("Kind of set") {
            Picker("Kind of set", selection: Binding(get: { round.members.first?.label ?? .working },
                                                    set: { model.setLabel($0, for: round) })) {
                Text("Working set").tag(SetLabel.working)
                Text("Warm-up").tag(SetLabel.warmup)
                Text("Drop set").tag(SetLabel.drop)
                Text("To failure").tag(SetLabel.failure)
            }
            .pickerStyle(.inline)
        }
        Section {
            Button {
                tempoText = round.members.first?.tempo ?? ""
                editingTempo = true
            } label: {
                Label(round.members.first?.tempo.map { "Tempo \($0)" } ?? "Tempo…", systemImage: "metronome")
            }
        }
        Section {
            let allDone = round.members.allSatisfy(\.isDone)
            Button { model.setDone(!allDone, round) } label: {
                Label(allDone ? "Mark \(round.isPair ? "both sides" : "set") not done" : "Mark \(round.isPair ? "both sides" : "set") done",
                      systemImage: allDone ? "circle" : "checkmark.circle.fill")
            }
        }
        ForEach(round.members, id: \.id) { set in
            Section(round.isPair ? Format.side(set.side) : "") {
                if set.kind != .hold && !set.isWarmup {
                    Picker(selection: field(set, \.repsInReserve)) {
                        Text("Not recorded").tag(Double?.none)
                        ForEach([0.0, 1, 2, 3, 4, 5], id: \.self) { Text(Format.number($0)).tag(Double?.some($0)) }
                    } label: {
                        Label("Reps in reserve", systemImage: "gauge.with.dots.needle.33percent")
                    }
                    .pickerStyle(.menu)
                }
                Picker(selection: field(set, \.range)) {
                    Text("Not recorded").tag(RangeOfMotion?.none)
                    Text("Full").tag(RangeOfMotion?.some(.full))
                    Text("Partial").tag(RangeOfMotion?.some(.partial))
                    Text("Short of end range").tag(RangeOfMotion?.some(.shortOfEndRange))
                } label: {
                    Label("Range of motion", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                }
                .pickerStyle(.menu)
                let sites = model.painSites(for: set)
                if (model.activeSets.first { $0.id == set.id } ?? set).pain != nil && sites.count > 1 {
                    Picker(selection: field(set, \.painInjuryID)) {
                        Text("Any of these").tag(String?.none)
                        ForEach(sites) { Text($0.label).tag(String?.some($0.id)) }
                    } label: {
                        Label("Pain is in", systemImage: "scope")
                    }
                    .pickerStyle(.menu)
                }
                Button {
                    noteText = set.notes
                    noteFor = set
                } label: {
                    Label(set.notes.isEmpty ? "Add note…" : "Edit note…", systemImage: "note.text")
                }
            }
        }
        Section {
            if round.isPair {
                if let left = round.left, round.right != nil {
                    Button { model.copyToOtherSide(left) } label: { Label("Copy left to right", systemImage: "arrow.right") }
                }
                if let right = round.right, round.left != nil {
                    Button { model.copyToOtherSide(right) } label: { Label("Copy right to left", systemImage: "arrow.left") }
                }
                if round.left == nil || round.right == nil {
                    Button { model.fillMissingSide(of: round) } label: {
                        Label("Add the \(round.left == nil ? "left" : "right") side", systemImage: "plus")
                    }
                }
            } else if let both = round.both {
                Button { model.split(both) } label: { Label("Split into left and right", systemImage: "rectangle.split.2x1") }
            }
            Button { model.duplicate(round) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button(role: .destructive) { model.remove(round) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func field<Value>(_ set: WorkoutSet, _ path: WritableKeyPath<WorkoutSet, Value>) -> Binding<Value> {
        Binding(get: { (model.activeSets.first { $0.id == set.id } ?? set)[keyPath: path] },
                set: { value in
                    guard var current = model.activeSets.first(where: { $0.id == set.id }) else { return }
                    current[keyPath: path] = value
                    model.update(current)
                })
    }
}
