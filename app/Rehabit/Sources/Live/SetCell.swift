import RehabitCore
import SwiftUI
import UIKit

// MARK: - A set

/// Load × reps (or seconds), with last session's numbers as the placeholders,
/// the pain chip, and tags for anything set from the menu.
struct SetCell: View {
    @Environment(AppModel.self) private var model
    let set: WorkoutSet
    let partner: WorkoutSet?
    let number: Int
    let label: String?
    /// The pain chip is always shown where an injured tissue is loaded, and
    /// elsewhere once a pain has been recorded.
    let showPain: Bool
    @State private var draft: WorkoutSet
    @State private var timingHold = false
    @State private var refusal: String?
    @State private var showingPlates = false
    @ScaledMetric(relativeTo: .body) private var loadWidth: CGFloat = 58
    @ScaledMetric(relativeTo: .body) private var repsWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var checkSize: CGFloat = 40

    init(set: WorkoutSet, partner: WorkoutSet?, number: Int, label: String?, showPain: Bool) {
        self.set = set; self.partner = partner; self.number = number; self.label = label; self.showPain = showPain
        _draft = State(initialValue: set)
    }

    private var previous: WorkoutSet? {
        let rounds = model.block(set.exercise).rounds
        let index = rounds.firstIndex { $0.members.contains { $0.id == set.id } } ?? 0
        return model.previousSet(exercise: set.exercise, side: set.side, index: index)
    }

    /// "Set 2", or "Warm-up set" (whose number is 0).
    private var setWords: String { draft.isWarmup ? "Warm-up set" : "Set \(number)" }

    private var sideWords: String { (self.set.side == .both ? "" : ", \(Format.side(self.set.side).lowercased())") + ", \(self.set.exercise)" }
    private var unitWords: String { draft.loadUnit == .lb ? "pounds" : "kilograms" }

    var body: some View {
        let last = previous
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let label {
                    Text(label).font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(minWidth: 12)
                }
                if draft.convention == .bodyweight {
                    Text("BW").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        .frame(width: loadWidth)
                        .accessibilityLabel("Body weight")
                } else {
                    NumberField(title: Format.number(last?.loadValue).ifEmpty(draft.convention == .bodyweightMinus ? "assist" : draft.loadUnit.rawValue),
                                value: $draft.loadValue, width: loadWidth, step: loadStep, fieldID: draft.id + "|load")
                        .accessibilityLabel(draft.convention == .bodyweightMinus ? "\(setWords)\(sideWords), assistance in \(unitWords)" : "\(setWords)\(sideWords), \(unitWords)")
                }
                Text("×").foregroundStyle(.secondary).accessibilityHidden(true)
                if draft.kind == .hold {
                    NumberField(title: Format.number(last?.holdSeconds).ifEmpty("s"), value: $draft.holdSeconds,
                                width: repsWidth, decimal: false, step: countStep, fieldID: draft.id + "|count")
                        .accessibilityLabel("\(setWords)\(sideWords), seconds held")
                    Text("s").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                } else {
                    NumberField(title: Format.number(last?.reps).ifEmpty("rep"), value: $draft.reps,
                                width: repsWidth, decimal: false, step: countStep, fieldID: draft.id + "|count")
                        .accessibilityLabel("\(setWords)\(sideWords), reps")
                }
                Spacer(minLength: 4)
                if draft.kind == .hold && !draft.isDone {
                    Button { timingHold = true } label: {
                        Image(systemName: "stopwatch").font(.title3).frame(width: checkSize, height: checkSize)
                    }
                    .accessibilityLabel("Time the hold")
                }
                doneButton
            }
            let tags = self.tags
            // Records are only claimed for a set marked done.
            let records = draft.isDone ? model.recordsBroken(by: draft) : []
            if !records.isEmpty {
                HStack(spacing: 4) {
                    ForEach(records, id: \.self) { kind in
                        HStack(spacing: 3) {
                            Image(systemName: "trophy.fill")
                            Text(kind.shortLabel)
                        }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundStyle(Color.orange)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                }
                .accessibilityLabel("Record: " + records.map(\.shortLabel).joined(separator: ", "))
            }
            if showPain || draft.pain != nil || !tags.isEmpty {
                WrapStack(spacing: 6) {
                    if showPain || draft.pain != nil {
                        PainChip(pain: $draft.pain, type: $draft.painType, context: "\(setWords)\(sideWords)")
                        if let limit = painLimit, draft.pain == nil {
                            Text("limit \(Format.number(limit.max))")
                                .font(.caption2).foregroundStyle(.secondary)
                                .accessibilityLabel("Plan's pain limit \(Format.number(limit.max)) for \(limit.injury)")
                        }
                    }
                    ForEach(tags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                }
            }
            if let limit = painLimit, let pain = draft.pain, pain > limit.max {
                Label("Above the limit of \(Format.number(limit.max)) in the plan for \(limit.injury)",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("pain-over-limit")
            }
                if let refusal, !draft.isDone {
                    Label(refusal, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                }
                let usesRIR = model.activeSets.contains { $0.exercise == draft.exercise && $0.repsInReserve != nil }
                if !draft.isWarmup && draft.kind != .hold && (usesRIR || plates != nil) {
                    HStack(spacing: 6) {
                        // Reps in reserve on the row once it is used for this exercise; first set from the set menu.
                        if usesRIR {
                        Menu {
                            Picker("Reps in reserve", selection: $draft.repsInReserve) {
                                Text("Not recorded").tag(Double?.none)
                                ForEach([0.0, 1, 2, 3, 4, 5], id: \.self) { Text(Format.number($0)).tag(Double?.some($0)) }
                            }
                        } label: {
                            Text(draft.repsInReserve.map { "RIR \(Format.number($0))" } ?? "RIR")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .foregroundStyle(draft.repsInReserve == nil ? Color.secondary : Color.primary)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        .accessibilityLabel("Reps in reserve, set \(number)\(sideWords)")
                        .accessibilityValue(draft.repsInReserve.map { Format.number($0) } ?? "not recorded")
                        }
                        if let plates {
                            Button { showingPlates = true } label: {
                                Label("Plates", systemImage: "circle.grid.2x1")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                            .popover(isPresented: $showingPlates) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(plates.perSide.isEmpty ? "Bar only" : "\(plates.perSide.map { Format.number($0) }.joined(separator: " + ")) \(draft.loadUnit.rawValue) per side")
                                        .font(.headline)
                                    Text("On a \(Format.number(Plates.bar(draft.loadUnit))) \(draft.loadUnit.rawValue) bar").font(.caption).foregroundStyle(.secondary)
                                    if plates.short > 0 {
                                        Text("\(Format.number(plates.short)) \(draft.loadUnit.rawValue) short of \(Format.number(draft.loadValue ?? 0)) with standard plates")
                                            .font(.caption).foregroundStyle(.orange)
                                    }
                                }
                                .padding(16)
                                .presentationCompactAdaptation(.popover)
                            }
                        }
                    }
                }
                if let last = last.map(inDraftUnit), lastDiffers(last) {
                    Button {
                        draft.copyPrescription(from: last, in: draft.loadUnit)
                    } label: {
                        Text("last \(Format.short(last))\(last.convention == .bodyweight || last.loadValue == nil ? "" : " \(last.loadUnit.rawValue)")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityLabel("Use last session's \(Format.short(last))")
                }
            if !draft.notes.isEmpty {
                Text(draft.notes).font(.caption).italic().foregroundStyle(.secondary).lineLimit(2)
            }
        }
        // Saved as it changes, so nothing typed is lost if the app is closed.
        .onChange(of: draft) { _, changed in model.update(changed, partner: partner) }
        // Changes made elsewhere (the menus, the linked side) come back in.
        .onChange(of: set) { _, changed in
            var mine = draft
            mine.updatedAt = changed.updatedAt
            if mine != changed { draft = changed }
        }
    }

    /// A large check at the row's end: planned until tapped, then done (and the rest starts).
    private var doneButton: some View {
        Button {
            if model.setDone(!draft.isDone, draft) {
                refusal = nil
                dismissKeyboard()
            } else {
                // Not marked: a set needs its reps (or seconds) before it counts as done.
                refusal = draft.kind == .hold ? "Enter seconds first" : "Enter reps first"
                FieldFocus.request(draft.id + "|count")
            }
        } label: {
            Image(systemName: draft.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: checkSize * 0.75, weight: .regular))
                .foregroundStyle(draft.isDone ? Color.green : Color.secondary.opacity(0.6))
                .frame(width: checkSize, height: checkSize)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(setWords)\(sideWords) done")
        .accessibilityValue(draft.isDone ? "done" : "not done")
        .sheet(isPresented: $timingHold) {
            HoldTimerView(set: draft).presentationDetents([.medium])
        }
    }

    private var loadStep: StepAction {
        let step = model.loadStep(for: draft.exercise, unit: draft.loadUnit)
        return StepAction(id: draft.id + "|load", label: "\(Format.number(step)) \(draft.loadUnit.rawValue)",
                          minus: { draft = model.stepped(draft, load: -1) },
                          plus: {
                              if draft.loadValue == nil, let last = previous?.loadValue { draft.loadValue = last }
                              else { draft = model.stepped(draft, load: 1) }
                          },
                          next: draft.id + "|count")
    }

    private var countStep: StepAction {
        StepAction(id: draft.id + "|count", label: draft.kind == .hold ? "5 s" : "1 rep",
                   minus: { draft = model.stepped(draft, count: -1) },
                   plus: { draft = model.stepped(draft, count: 1) },
                   next: nextSetID.map { $0 + (draft.convention == .bodyweight ? "|count" : "|load") })
    }

    /// The set after this one in the workout, for Next on its reps.
    private var nextSetID: String? {
        let ordered = model.activeSets.sorted { $0.position < $1.position }
        guard let at = ordered.firstIndex(where: { $0.id == draft.id }), at + 1 < ordered.count else { return nil }
        return ordered[at + 1].id
    }

    /// Plates per side for a barbell lift logged as the total.
    private var plates: PlateLoad? {
        guard draft.convention == .total, let total = draft.loadValue, total > 0,
              draft.exercise.localizedCaseInsensitiveContains("barbell") else { return nil }
        return Plates.load(total: total, unit: draft.loadUnit)
    }

    /// Last session's set in this set's unit, so the chip reads and copies in
    /// the unit the exercise is in now (rounded to whole pounds or half kilograms).
    /// The lowest pain-during limit set in a plan for an active injury on this
    /// set's side, when the exercise loads an injured tissue.
    private var painLimit: (max: Double, injury: String)? {
        guard showPain else { return nil }
        // Only injuries whose tissues this exercise loads (a quarter share or more); any tissue when it has no movement mapped.
        let pattern = model.library.pattern(draft.pattern)
        let loaded = Set((pattern?.links ?? []).filter { $0.share >= 0.25 }.map(\.tissue))
        let limits = model.injuries.compactMap { injury -> (max: Double, injury: String)? in
            guard injury.isActive, let max = injury.plan?.rule?.duringMax,
                  pattern == nil || !loaded.isDisjoint(with: injury.tissues),
                  draft.side == .both || injury.side.bodySides.contains(draft.side) else { return nil }
            return (max, injury.label)
        }
        return limits.min { $0.max < $1.max }
    }

    private func inDraftUnit(_ last: WorkoutSet) -> WorkoutSet {
        guard last.loadUnit != draft.loadUnit, let load = last.loadValue else { return last }
        var copy = last
        let kg = load * last.loadUnit.kilograms
        let raw = kg / draft.loadUnit.kilograms
        copy.loadValue = draft.loadUnit == .lb ? raw.rounded() : (raw * 2).rounded() / 2
        copy.loadUnit = draft.loadUnit
        return copy
    }

    private func lastDiffers(_ last: WorkoutSet?) -> Bool {
        guard let last else { return false }
        return last.loadValue != draft.loadValue || last.reps != draft.reps || last.holdSeconds != draft.holdSeconds
    }

    private var tags: [String] {
        var out: [String] = []
        if let tempo = draft.tempo {
            out.append("tempo \(tempo)" + (draft.kind == .reps ? draft.timeUnderTension.map { " · \(Format.number($0.rounded())) s under tension" } ?? "" : ""))
        }
        // A slip of the thumb ("1015 lb") is shown, not silently counted.
        let heavy = draft.loadUnit == .lb ? 1000.0 : 450.0
        if (draft.loadValue ?? 0) > heavy || (draft.reps ?? 0) > 100 || (draft.holdSeconds ?? 0) > 900 {
            out.append("check this number")
        }
        if let rir = draft.repsInReserve, draft.kind == .hold { out.append("RIR \(Format.number(rir))") }
        switch draft.range {
        case .partial: out.append("partial")
        case .shortOfEndRange: out.append("short of end range")
        case .full: out.append("full range")
        case nil: break
        }
        return out
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
