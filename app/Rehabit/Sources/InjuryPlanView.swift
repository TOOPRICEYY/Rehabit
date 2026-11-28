import RehabitCore
import SwiftUI

// MARK: On the injury page

/// A limit as a small purple token: "Pain ≤ 3 during".
struct LimitToken: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Palette.injury.opacity(0.15), in: Capsule())
            .foregroundStyle(.primary)
    }
}

/// The plan: the limits as tokens, who set them and the next visit, with
/// an Edit pencil in the card's header.
struct PlanCard: View {
    @Environment(AppModel.self) private var model
    let injury: Injury
    let onEdit: () -> Void

    var body: some View {
        let plan = injury.plan ?? InjuryPlan()
        DashboardCard(title: "Plan", systemImage: "list.clipboard", tint: Palette.injury) {
            if !plan.isEmpty {
                Button(action: onEdit) { Image(systemName: "pencil").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Edit plan")
            }
        } content: {
            if plan.isEmpty {
                Text("No plan yet").foregroundStyle(.secondary)
                Button(action: onEdit) { Label("Add a plan", systemImage: "plus.circle") }
                    .buttonStyle(.bordered)
            } else {
                let tokens = model.ruleShort(for: injury)
                if !tokens.isEmpty {
                    HStack(alignment: .center, spacing: 6) {
                        WrapStack(spacing: 6) { ForEach(tokens, id: \.self) { LimitToken(text: $0) } }
                        InfoButton(topic: .limits)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Limits: \(tokens.joined(separator: ", "))")
                }
                if let glance = model.planGlance(for: injury), let routine = glance.routine, let done = glance.sessionsText {
                    Label("\(routine.name) · \(done)", systemImage: "dumbbell")
                        .font(.subheadline)
                }
                if let visit = plan.nextVisit {
                    Label("Next visit \(visit.readable)", systemImage: "calendar.badge.clock")
                        .font(.subheadline)
                }
                if !plan.setBy.isEmpty {
                    Text("Set by \(plan.setBy)").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The sessions since the injury began against its limits: the counts in one
/// line, then the last three, with the rest a push away.
struct SessionsAgainstLimitsCard: View {
    @Environment(AppModel.self) private var model
    let injury: Injury

    var body: some View {
        let checks = model.ruleChecks(for: injury)
        let summary = model.ruleSummary(for: injury)
        DashboardCard(title: "Sessions against limits", systemImage: "checklist", tint: Palette.injury) {
            if checks.isEmpty {
                Text("No sessions in the last 4 weeks").foregroundStyle(.secondary)
            } else {
                if let summary, let rule = injury.plan?.rule {
                    VStack(alignment: .leading, spacing: 4) {
                        if rule.duringMax != nil {
                            TallyLine(name: "Pain during", within: summary.duringWithin, over: summary.duringOver,
                                      unknown: summary.duringUnknown)
                        }
                        if rule.settleHours != nil {
                            TallyLine(name: "Settled", within: summary.settleWithin, over: summary.settleOver,
                                      unknown: summary.settleUnknown)
                        }
                    }
                }
                VStack(spacing: 10) {
                    ForEach(checks.prefix(3)) { check in RuleCheckRow(check: check, rule: injury.plan?.rule) }
                }
                if checks.count > 3 {
                    NavigationLink {
                        RuleChecksList(injuryID: injury.id)
                    } label: {
                        Label("All sessions (\(checks.count))", systemImage: "list.bullet")
                    }
                }
            }
        }
    }
}

/// One limit over the period: "Pain during  5 ✓  1 !  3 ?", said in words to VoiceOver.
struct TallyLine: View {
    let name: String
    let within: Int, over: Int, unknown: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { title; Spacer(minLength: 4); counts }
            VStack(alignment: .leading, spacing: 2) { title; counts }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(within) within, \(over) over, \(unknown) not known")
    }

    private var title: some View { Text(name).font(.subheadline).foregroundStyle(.secondary) }

    private var counts: some View {
        HStack(spacing: 12) {
            part(within, .within)
            part(over, .over)
            part(unknown, .unknown)
        }
    }

    private func part(_ n: Int, _ outcome: RuleOutcome) -> some View {
        HStack(spacing: 3) {
            Text("\(n)").font(.headline.monospacedDigit()).fontDesign(.rounded)
            OutcomeMark(outcome: outcome, size: 22)
        }
    }
}

/// Every session against the limits, for the "All sessions" push.
struct RuleChecksList: View {
    @Environment(AppModel.self) private var model
    let injuryID: String

    var body: some View {
        let injury = model.injuries.first { $0.id == injuryID }
        List {
            if let injury {
                ForEach(model.ruleChecks(for: injury)) { RuleCheckRow(check: $0, rule: injury.plan?.rule) }
            }
        }
        .navigationTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One session and how it sat against the limits, as tokens. The mark is a
/// shape and a word, never only a colour.
struct RuleCheckRow: View {
    let check: RuleCheck
    let rule: PainRule?

    private var outcome: RuleOutcome { CoreStandIn.outcome(check) }

    private var word: String {
        switch outcome {
        case .within: return "Within"
        case .over: return "Over"
        case .unknown:
            // One limit kept and the other not known is said as such, not as nothing known.
            return [check.duringOutcome, check.settleOutcome].contains(.within) ? "Partly known" : "Not known"
        }
    }

    var body: some View {
        let tokens = CoreStandIn.tokens(check, rule: rule)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            OutcomeMark(outcome: outcome)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(check.day.readable) · \(check.title)").font(.subheadline.weight(.semibold))
                Text(tokens.map { "\($0.text) \(symbol($0.outcome))" }.joined(separator: " · "))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text(word).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(check.day.readable), \(check.title). \(outcome == .unknown ? word : "\(word) the limits"). \(check.sentence)")
        .accessibilityIdentifier("rule-check")
    }

    private func symbol(_ outcome: RuleOutcome) -> String {
        switch outcome {
        case .within: return "✓"
        case .over: return "!"
        case .unknown: return ""
        }
    }
}

/// Within is a plain check, over an exclamation mark in a circle, not known a
/// dashed circle with a question mark.
struct OutcomeMark: View {
    let outcome: RuleOutcome
    var size: CGFloat = 26

    var body: some View {
        Group {
            switch outcome {
            case .within:
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.success)
            case .over:
                Image(systemName: "exclamationmark")
                    .font(.footnote.weight(.heavy))
                    .padding(4)
                    .overlay(Circle().stroke(lineWidth: 1.5))
                    .foregroundStyle(Palette.warning)
            case .unknown:
                Image(systemName: "questionmark")
                    .font(.caption.weight(.semibold))
                    .padding(4)
                    .overlay(Circle().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The milestones, each with a progress bar when it names a load or a count,
/// and a box to tick by hand (touch and hold to give another day).
struct MilestonesCard: View {
    @Environment(AppModel.self) private var model
    let injury: Injury
    @State private var datingMilestone: Milestone?

    var body: some View {
        DashboardCard(title: "Milestones", systemImage: "flag.checkered", tint: Palette.injury) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(model.milestones(for: injury)) { progress in
                    MilestoneRow(progress: progress, text: model.milestoneText(progress.milestone)) {
                        model.setMilestone(progress.milestone.id, done: progress.milestone.doneOn == nil, for: injury)
                    }
                    .contextMenu {
                        Button { datingMilestone = progress.milestone } label: {
                            Label("Done on a day…", systemImage: "calendar")
                        }
                        if progress.milestone.doneOn != nil {
                            Button(role: .destructive) {
                                model.setMilestone(progress.milestone.id, done: false, for: injury)
                            } label: { Label("Take the tick away", systemImage: "xmark") }
                        }
                    }
                }
            }
        }
        .sheet(item: $datingMilestone) { milestone in
            MilestoneDaySheet(milestone: milestone) { day in
                model.setMilestone(milestone.id, done: true, for: injury, on: day)
            }
        }
    }
}

private struct MilestoneRow: View {
    let progress: MilestoneProgress
    let text: String
    let onToggle: () -> Void

    var body: some View {
        let byHand = progress.milestone.exercise == nil
        let title = progress.milestone.title
        let name = title.isEmpty ? text : title
        let unit = progress.measure == .load ? progress.milestone.loadUnit.rawValue
            : (progress.set?.kind == .hold ? "s" : "reps")
        // A set already met it: the flag says so and there is nothing to tick.
        let tickable = byHand || progress.milestone.doneOn != nil || !progress.isReached
        let content = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: tickable ? (progress.milestone.doneOn == nil ? "square" : "checkmark.square.fill") : "flag.checkered")
                .font(.title3)
                .foregroundStyle(progress.isReached ? Palette.success : Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).foregroundStyle(.primary)
                if !byHand && name != text {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                }
                if !progress.isReached, let fraction = progress.fraction, let current = progress.current, let target = progress.target {
                    ProgressView(value: fraction)
                        .tint(Palette.injury)
                    Text("\(Format.number((current * 10).rounded() / 10)) of \(Format.number(target)) \(unit)")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                } else if let day = progress.reachedOn {
                    Text(progress.milestone.doneOn != nil ? "Ticked \(day.readable)" : "Reached \(day.readable)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        let spoken = "\(name). \(byHand || name == text ? "" : "\(text). ")\(progress.isReached ? "" : "Not reached yet. ")\(progress.sentence)"
        if tickable {
            Button(action: onToggle) { content }
                .buttonStyle(.plain)
                .accessibilityLabel(spoken)
                .accessibilityHint(progress.milestone.doneOn == nil ? "Ticks it as done today. Touch and hold to pick another day." : "Takes the tick away")
                .accessibilityAddTraits(progress.milestone.doneOn == nil ? [] : .isSelected)
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
    }
}

/// The day a milestone was reached, when it was not today (seen in clinic, say).
private struct MilestoneDaySheet: View {
    @Environment(\.dismiss) private var dismiss
    let milestone: Milestone
    let onPick: (Day) -> Void
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Reached on", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            .navigationTitle(milestone.title.isEmpty ? "Milestone" : milestone.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onPick(Day(date)); dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: Editing

/// Who set the plan, as one of the usual answers or in the person's words.
private enum SetByChoice: Hashable {
    case therapist, me, other

    static let therapistText = "My physical therapist"
    static let meText = "Me"
}

struct InjuryPlanEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let injury: Injury
    @State private var duringMax: Double?
    @State private var settleHours: Double?
    @State private var setBy: SetByChoice?
    @State private var setByText = ""
    @State private var hasVisit = false
    /// Nil until a day is picked.
    @State private var visit: Date?
    @State private var milestones: [Milestone] = []
    @State private var editing: MilestoneDraft?
    /// The routine that is the plan's rehab session, and how many times a week.
    @State private var routineID: String?
    @State private var timesAWeek: Int?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    choice(.therapist, SetByChoice.therapistText)
                    choice(.me, SetByChoice.meText)
                    choice(.other, "Someone else")
                    if setBy == .other {
                        TextField("Name, such as Dana, physio", text: $setByText)
                    }
                } header: {
                    Text("Who set it")
                } footer: {
                    Text("From your therapist or your own.")
                }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Most pain during a set")
                        Text(duringMax.map { "No higher than \(Format.number($0)) out of 10." } ?? "No limit")
                            .font(.caption).foregroundStyle(.secondary)
                        ChipGrid.pain($duringMax)
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Settle within")
                            Text("Back to the level before. Empty for none.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        NumberField(title: "Hours", value: $settleHours, width: 72)
                            .accessibilityLabel("Settle within, hours")
                        Text("hours").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    if let hours = settleHours, hours > 60 {
                        Text("The longest time that can be set is 60 hours.").font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    HStack {
                        Text("Pain limits")
                        InfoButton(topic: .limits).textCase(nil)
                    }
                }
                Section {
                    ForEach(milestones) { milestone in
                        Button {
                            editing = MilestoneDraft(milestone, model: model)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(milestone.title.isEmpty ? model.milestoneText(milestone) : milestone.title)
                                    .foregroundStyle(.primary)
                                Text(milestone.exercise == nil ? "Ticked by hand" : model.milestoneText(milestone))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityHint("Edits the milestone")
                    }
                    .onDelete { milestones.remove(atOffsets: $0) }
                    .onMove { milestones.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        editing = MilestoneDraft(unit: model.profile.unit)
                    } label: {
                        Label("Add milestone", systemImage: "plus.circle")
                    }
                } header: {
                    Text("Milestones")
                }
                Section {
                    Picker("Rehab session", selection: $routineID) {
                        Text("None").tag(String?.none)
                        ForEach(model.routines) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    if routineID != nil {
                        Stepper(value: Binding(get: { timesAWeek ?? 3 }, set: { timesAWeek = $0 }), in: 1...14) {
                            LabeledContent("Times a week", value: timesAWeek.map { "\($0)" } ?? "Not set")
                        }
                        .accessibilityValue(timesAWeek.map { "\($0)" } ?? "Not set")
                    }
                } header: {
                    Text("Rehab session")
                }
                Section {
                    Toggle("Next visit booked", isOn: $hasVisit)
                    if hasVisit {
                        // Picked on purpose: turning the switch on does not quietly book today.
                        DatePicker("Next visit", selection: Binding(get: { visit ?? Date() }, set: { visit = $0 }),
                                   in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                            .datePickerStyle(.graphical)
                        if visit == nil {
                            Text("Pick the day").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Next visit")
                }
            }
            .navigationTitle("Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(setBy == .other && setByText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(item: $editing) { draft in
                MilestoneEditorView(draft: draft) { saved in
                    if let at = milestones.firstIndex(where: { $0.id == saved.id }) { milestones[at] = saved }
                    else { milestones.append(saved) }
                }
            }
            .keyboardStepBar()
            .onAppear(perform: load)
        }
    }

    private func choice(_ value: SetByChoice, _ text: String) -> some View {
        Button {
            setBy = setBy == value ? nil : value
        } label: {
            HStack {
                Text(text).foregroundStyle(.primary)
                Spacer()
                if setBy == value { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .accessibilityAddTraits(setBy == value ? .isSelected : [])
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let plan = injury.plan else { return }
        duringMax = plan.rule?.duringMax
        settleHours = plan.rule?.settleHours
        switch plan.setBy {
        case "": setBy = nil
        case SetByChoice.therapistText: setBy = .therapist
        case SetByChoice.meText: setBy = .me
        default: setBy = .other; setByText = plan.setBy
        }
        if let day = plan.nextVisit { hasVisit = true; visit = day.start() }
        milestones = plan.milestones
        routineID = plan.routineID; timesAWeek = plan.frequencyPerWeek
    }

    private func save() {
        guard var current = model.injuries.first(where: { $0.id == injury.id }) else { dismiss(); return }
        let who: String
        switch setBy {
        case .therapist: who = SetByChoice.therapistText
        case .me: who = SetByChoice.meText
        case .other: who = setByText.trimmingCharacters(in: .whitespacesAndNewlines)
        case nil: who = ""
        }
        // A tick given on the injury's screen while this sheet was open is kept.
        let ticks = Dictionary((current.plan?.milestones ?? []).map { ($0.id, $0.doneOn) }, uniquingKeysWith: { a, _ in a })
        let kept = milestones.map { milestone -> Milestone in
            var copy = milestone
            if let tick = ticks[milestone.id] { copy.doneOn = tick }
            return copy
        }
        let plan = InjuryPlan(rule: PainRule(duringMax: duringMax, settleHours: settleHours), milestones: kept,
                              setBy: who, nextVisit: hasVisit ? visit.map { Day($0) } : nil,
                              // The rehab session and how often are set elsewhere and kept as they are.
                              routineID: current.plan?.routineID, frequencyPerWeek: current.plan?.frequencyPerWeek)
        current.plan = plan.isEmpty ? nil : plan
        model.save(current)
        // The rehab session goes through the core, which keeps the plan whole around it.
        let routine = routineID.flatMap { id in model.routines.first { $0.id == id } }
        let often = routine == nil ? nil : timesAWeek
        if let saved = model.injuries.first(where: { $0.id == current.id }),
           saved.plan?.routineID != routine?.id || saved.plan?.frequencyPerWeek != often {
            model.setPlanRoutine(routine, timesAWeek: often, for: saved)
        }
        dismiss()
    }
}

/// A milestone while it is being written.
struct MilestoneDraft: Identifiable {
    var id = UUID().uuidString
    var title = ""
    var exercise: String?
    var isHold = false
    var loadValue: Double?
    var loadUnit: WeightUnit
    var count: Double?
    var maxPain: Double?
    var doneOn: Day?

    /// A new milestone, in the unit the person logs in.
    init(unit: WeightUnit) { loadUnit = unit }

    @MainActor init(_ milestone: Milestone, model: AppModel) {
        id = milestone.id; title = milestone.title; exercise = milestone.exercise
        loadValue = milestone.loadValue; loadUnit = milestone.loadUnit; count = milestone.count
        maxPain = milestone.maxPain; doneOn = milestone.doneOn
        if let name = milestone.exercise {
            isHold = (model.library.catalogue + model.customExercises)
                .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.kind == .hold
        }
    }

    var milestone: Milestone {
        Milestone(id: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines), exercise: exercise,
                  loadValue: exercise == nil ? nil : loadValue, loadUnit: loadUnit,
                  count: exercise == nil ? nil : count, maxPain: exercise == nil ? nil : maxPain, doneOn: doneOn)
    }
}

struct MilestoneEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: MilestoneDraft
    let onSave: (Milestone) -> Void
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title, such as Stairs without the rail", text: $draft.title, axis: .vertical)
                } header: {
                    Text("Milestone")
                }
                Section {
                    if let exercise = draft.exercise {
                        LabeledContent("Exercise", value: exercise)
                        Button("Change exercise") { picking = true }
                        Button("Remove exercise", role: .destructive) { draft.exercise = nil }
                    } else {
                        Button { picking = true } label: { Label("Choose an exercise", systemImage: "dumbbell") }
                    }
                } header: {
                    Text("Exercise (optional)")
                } footer: {
                    if draft.exercise != nil { Text("Leave a field empty for any.") }
                }
                if draft.exercise != nil {
                    Section("What a set needs") {
                        HStack {
                            Text("Load, at least")
                            Spacer()
                            NumberField(title: "Load", value: $draft.loadValue, width: 80)
                                .accessibilityLabel("Load, at least")
                            Picker("Unit", selection: $draft.loadUnit) {
                                ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 90)
                            .accessibilityLabel("Load unit")
                        }
                        HStack {
                            Text(draft.isHold ? "Seconds held, at least" : "Reps, at least")
                            Spacer()
                            NumberField(title: draft.isHold ? "Seconds" : "Reps", value: $draft.count, width: 80)
                                .accessibilityLabel(draft.isHold ? "Seconds held, at least" : "Reps, at least")
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Pain on the set, at most")
                            Text(draft.maxPain.map { "\(Format.number($0)) or less, and recorded on the set" } ?? "Any pain")
                                .font(.caption).foregroundStyle(.secondary)
                            ChipGrid.pain($draft.maxPain)
                        }
                    }
                }
            }
            .navigationTitle(draft.title.isEmpty && draft.exercise == nil ? "New milestone" : "Milestone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onSave(draft.milestone); dismiss() }
                        .fontWeight(.semibold)
                        .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.exercise == nil)
                }
            }
            .keyboardStepBar()
            .sheet(isPresented: $picking) {
                ExercisePickerView(title: "Choose exercise") { exercise, _ in
                    draft.exercise = exercise.name
                    draft.isHold = exercise.kind == .hold
                    picking = false
                }
            }
        }
    }
}
