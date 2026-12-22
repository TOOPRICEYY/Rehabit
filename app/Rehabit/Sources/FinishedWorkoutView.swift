import RehabitCore
import SwiftUI

/// A finished workout, logged here or imported. Read-only until Edit is
/// tapped, so scrolling through history never changes anything by accident.
/// In Edit, changes save as they are made, as in a live workout.
struct WorkoutDetailView: View {
    @Environment(AppModel.self) private var model
    let workoutID: String
    @State private var editing = false
    @State private var editingInfo = false
    @State private var picking = false
    @Environment(LiveWorkoutCoordinator.self) private var live
    @State private var namingRoutine = false
    @State private var routineName = ""
    @State private var savedRoutine: String?
    @State private var replacing: Routine?
    @State private var merging = false
    @State private var separating: Workout?

    init(workout: Workout) { workoutID = workout.id }

    private var workout: Workout? { model.workouts.first { $0.id == workoutID } }

    var body: some View {
        if let workout {
            content(workout)
        } else if let whole = model.workouts.first(where: { model.merged(into: $0).contains { $0.id == workoutID } }) {
            ContentUnavailableView {
                Label("Merged", systemImage: "arrow.triangle.merge")
            } description: {
                Text("This recording is now part of \(whole.title).")
            } actions: {
                NavigationLink("Show \(whole.title)") { WorkoutDetailView(workout: whole) }
            }
        } else {
            ContentUnavailableView("Workout deleted", systemImage: "trash")
        }
    }

    private func saveRoutine(replacing old: Routine?) {
        guard let workout else { return }
        var routine = model.routine(from: workout, name: routineName)
        if let old { routine.id = old.id }
        model.save(routine)
        savedRoutine = model.routines.first { $0.id == routine.id }?.name ?? routine.name
    }

    private func content(_ workout: Workout) -> some View {
        let sets = model.sets(of: workout)
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workout.start.formatted(date: .complete, time: .shortened)).font(.subheadline)
                    if let end = workout.end, end > workout.start {
                        Text(workout.activity != nil ? Format.duration(minutes: end.timeIntervalSince(workout.start) / 60)
                             : "\(Int(end.timeIntervalSince(workout.start) / 60)) min · \(sets.count) \(sets.count == 1 ? "set" : "sets")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let source = Self.source(workout) {
                        Text("Imported from \(source)").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(model.merged(into: workout)) { watch in
                        Label("Merged with \(Self.source(watch) ?? "a watch recording"), \(Format.span(watch))", systemImage: "applewatch")
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("merged-with")
                    }
                    if !editing, let effort = workout.effort {
                        Text(Format.effort(effort))
                            .font(.subheadline.weight(.medium))
                            .padding(.top, 2)
                            .accessibilityIdentifier("workout-effort")
                    }
                    if !workout.notes.isEmpty {
                        Text(workout.notes).font(.callout).padding(.top, 4)
                    }
                }
                if editing {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(workout.effort.map { "How hard it was: \(Format.number($0)) of 10" } ?? "How hard it was: not given")
                            .font(.subheadline)
                            .accessibilityIdentifier("workout-effort")
                        EffortChipStrip(value: Binding(get: { workout.effort },
                                                       set: { model.setEffort($0, for: workout) }))
                        Text("0 is no effort at all, 10 is the hardest you could do. Tap the chosen number to clear it.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if editing {
                    Button { editingInfo = true } label: {
                        Label("Name, notes and times…", systemImage: "pencil")
                    }
                }
            }
            if let activity = workout.activity { ActivitySection(activity: activity, workout: workout) }
            HeartRateSection(workout: workout)
            SettlingSection(workout: workout)
            ForEach(ExerciseBlock.blocks(sets)) { block in
                Section {
                    let ordered = block.sets.sorted { $0.position < $1.position }
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, set in
                        if editing {
                            FinishedSetRow(set: set, number: ordered.prefix(index + 1).filter { !$0.isWarmup }.count)
                                .swipeActions {
                                    Button("Delete", systemImage: "trash", role: .destructive) { model.removeSet(id: set.id) }
                                }
                        } else {
                            ReadOnlySetRow(set: set, number: ordered.prefix(index + 1).filter { !$0.isWarmup }.count)
                        }
                    }
                    if editing, let last = block.sets.max(by: { $0.position < $1.position }) {
                        Button {
                            var added = model.addSet(model.catalogueEntry(for: last), side: last.side, to: workout.id)
                            // Start from the last set's numbers, as a live workout does.
                            if var new = added {
                                new.copyPrescription(from: last, in: new.loadUnit)
                                model.update(new)
                                added = new
                            }
                        } label: {
                            Label("Add set", systemImage: "plus").font(.subheadline.weight(.medium))
                        }
                    }
                } header: {
                    NavigationLink {
                        ExerciseHistoryView(exercise: block.exercise)
                    } label: {
                        HStack(spacing: 4) {
                            Text(block.exercise).font(.headline).foregroundStyle(Color(uiColor: .label))
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .textCase(nil)
                    .accessibilityHint("Shows the history and records for this exercise")
                }
            }
            if editing && workout.activity == nil {
                Section {
                    Button { picking = true } label: { Label("Add exercise", systemImage: "plus.circle") }
                }
            }
        }
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(editing ? "Done" : "Edit") {
                    if editing { dismissKeyboard() }
                    editing.toggle()
                }
                .fontWeight(editing ? .semibold : .regular)
            }
            // An activity from the watch has no sets to repeat or keep as a routine.
            if !editing && workout.activity == nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Repeat this workout", systemImage: "arrow.clockwise") { live.repeatWorkout(workout) }
                        Button("Save as routine…", systemImage: "list.bullet.clipboard") {
                            routineName = workout.title
                            namingRoutine = true
                        }
                        if !model.mergePartners(for: workout).isEmpty {
                            Button(AppModel.isFromWatch(workout) ? "Merge with a logged workout…" : "Merge with a watch recording…",
                                   systemImage: "arrow.triangle.merge") { merging = true }
                        }
                        ForEach(model.merged(into: workout)) { watch in
                            Button("Separate from \(Self.source(watch) ?? "the watch recording")…",
                                   systemImage: "arrow.triangle.branch") { separating = watch }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .alert("Save as routine", isPresented: $namingRoutine) {
            TextField("Routine name", text: $routineName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let existing = model.routine(named: routineName) { replacing = existing } else { saveRoutine(replacing: nil) }
            }
        } message: {
            Text("Keeps the exercises, rounds, sides, supersets and tempo. Each set starts from the last session when the routine is started.")
        }
        .confirmationDialog("A routine called \(replacing?.name ?? "") already exists",
                            isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }),
                            titleVisibility: .visible) {
            Button("Replace it") { saveRoutine(replacing: replacing); replacing = nil }
            Button("Keep both") { saveRoutine(replacing: nil); replacing = nil }
        } message: {
            Text("Replacing keeps its place in Routines and swaps in this workout's exercises.")
        }
        .alert("Routine saved", isPresented: Binding(get: { savedRoutine != nil }, set: { if !$0 { savedRoutine = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(savedRoutine ?? "") is in Routines on the Workouts tab.")
        }
        .alert("Separate the recording?", isPresented: Binding(get: { separating != nil }, set: { if !$0 { separating = nil } }),
               presenting: separating) { watch in
            Button("Separate", role: .destructive) { model.separate(watch) }
            Button("Cancel", role: .cancel) {}
        } message: { watch in
            Text("\(watch.title) becomes a workout of its own again and is counted. The sets and heart rate it added leave the workouts you logged.")
        }
        .sheet(isPresented: $merging) { MergeSheet(workout: workout) }
        .sheet(isPresented: $editingInfo) { WorkoutInfoEditor(workout: workout) }
        .sheet(isPresented: $picking) {
            ExercisePickerView(title: "Add exercise") { exercise, mode in
                for side in mode.sides { model.addSet(exercise, side: side, to: workout.id) }
                picking = false
            }
        }
        // Edits are saved as made; leave a fresh export for the Mac shortly after.
        .onChange(of: sets) { _, _ in MacSync.shared.changed(model) }
        .onChange(of: workout) { _, _ in MacSync.shared.changed(model) }
    }



    static func source(_ workout: Workout) -> String? {
        if workout.id.hasPrefix("hevy:") { return "Hevy" }
        if workout.id.hasPrefix("garmin:") { return "Garmin" }
        if workout.id.hasPrefix("apple_health:") { return "Apple Health" }
        return nil
    }
}

/// A run, ride, walk or other session from the watch: its totals, and no sets.
struct ActivitySection: View {
    @Environment(AppModel.self) private var model
    let activity: ActivitySummary
    let workout: Workout

    var body: some View {
        let unit = model.profile.unit
        Section {
            Label(activity.name, systemImage: Format.activityIcon(activity.type))
                .font(.headline)
            if let minutes = workout.minutes { LabeledContent("Time", value: Format.duration(minutes: minutes)) }
            if let d = activity.distanceMeters { LabeledContent("Distance", value: Format.distance(d, unit: unit)) }
            if let pace = Format.pace(activity, minutes: workout.minutes, unit: unit) { LabeledContent("Pace", value: pace) }
            if let hr = activity.averageHeartRate {
                LabeledContent("Heart rate", value: activity.maxHeartRate.map { "\(Int(hr)) average, \(Int($0)) highest" } ?? "\(Int(hr)) average")
            }
            if let up = activity.elevationGainMeters {
                LabeledContent("Climb", value: unit == .lb ? "\(Int((up * 3.28084).rounded())) ft" : "\(Int(up.rounded())) m")
            }
            if let steps = activity.steps { LabeledContent("Steps", value: steps.formatted(.number.precision(.fractionLength(0)))) }
            if let kcal = activity.calories { LabeledContent("Calories", value: "\(Int(kcal.rounded())) kcal") }
            if let pair = model.activityOverlaps.first(where: { $0.other.id == workout.id }) {
                Label("Counted once with \(pair.counted.title)", systemImage: "link")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if activity.countsAs == AppModel.notCounted {
                Text("Not counted as load: you chose to leave it out")
                    .font(.subheadline)
                    .accessibilityIdentifier("activity-load")
            } else if let load = model.activityLoad(for: workout) {
                Text(loadLine(load))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("activity-load")
                // Which active injuries this session's load reaches.
                let reached = injuriesLoaded(by: load.pattern)
                if load.effectiveReps >= 0.5, !reached.isEmpty {
                    Label("Loads \(reached.map(\.label).joined(separator: ", "))", systemImage: "bandage.fill")
                        .font(.subheadline)
                        .foregroundStyle(Palette.injury)
                        .accessibilityIdentifier("activity-injury")
                }
            }
            Menu {
                Picker("Counts as", selection: Binding(get: { activity.countsAs ?? "" }, set: { choose($0.isEmpty ? nil : $0) })) {
                    Text("As recorded (\(activity.name))").tag("")
                    ForEach(model.activityKinds, id: \.id) { kind in Text(kind.name).tag(kind.id) }
                    Text("Doesn't count").tag(AppModel.notCounted)
                }
            } label: {
                LabeledContent("Counts as", value: countsAsName)
            }
            .accessibilityIdentifier("activity-counts-as")
        } header: {
            Text("Activity")
        } footer: {
            Text("Load is worked out from the kind of activity, its length, its steps and, when known, heart rate. If the recorded kind is wrong or vague, such as Cardio for a stationary bike or pickleball, choose what it was.")
        }
        .confirmationDialog("Change all \(model.sessionsLike(workout)) “\(workout.title)” sessions?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("All \(model.sessionsLike(workout)) sessions") {
                if let kind = pending { model.setActivityCountsAs(kind, for: workout, sameName: true) }
                pending = nil
            }
            Button("Only this one") {
                if let kind = pending { model.setActivityCountsAs(kind, for: workout, sameName: false) }
                pending = nil
            }
        }
    }

    @State private var pending: String??

    private var countsAsName: String {
        guard let kind = activity.countsAs else { return "As recorded" }
        if kind == AppModel.notCounted { return "Doesn't count" }
        return model.activityKinds.first { $0.id == kind }?.name ?? kind
    }

    /// One session, or every session with the same name when there are more.
    private func choose(_ kind: String?) {
        if model.sessionsLike(workout) > 1 { pending = .some(kind) } else {
            model.setActivityCountsAs(kind, for: workout, sameName: false)
        }
    }

    /// Active injuries with a tissue the pattern loads at a quarter share or more.
    private func injuriesLoaded(by pattern: String?) -> [Injury] {
        guard let links = model.library.pattern(pattern)?.links else { return [] }
        let tissues = Set(links.filter { $0.share >= 0.25 }.map(\.tissue))
        return model.injuries.filter { $0.isActive && !tissues.isDisjoint(with: $0.tissues) }
    }

    /// One plain line on what the session counts as. No verdicts.
    private func loadLine(_ load: (pattern: String?, effectiveReps: Double, tissue: Tissue?)) -> String {
        if load.effectiveReps >= 0.5, let tissue = load.tissue {
            let reps = max(1, Int(load.effectiveReps.rounded()))
            return "Counts as load: about \(reps) effective \(reps == 1 ? "rep" : "reps") on the \(tissue.name.lowercased())"
        }
        if load.pattern == nil, activity.type.lowercased().contains("walk") {
            return "Not counted as load: its steps are already counted"
        }
        if let pattern = load.pattern {
            // Known kind, but nothing beyond its steps or no length to count.
            let name = model.activityKinds.first { $0.id == pattern }?.name ?? pattern
            return "Not counted as load beyond its steps (\(name.lowercased()))"
        }
        return "Not counted as load: \(activity.name.lowercased()) has no load rule; choose what it was below"
    }
}

/// A set as logged, with its side named when it is one side only. Only pain
/// can be changed here: pain is often noted after the fact, imported sets included.
struct ReadOnlySetRow: View {
    @Environment(AppModel.self) private var model
    let set: WorkoutSet
    var number: Int? = nil
    @State private var pain: Double?
    @State private var type: PainType?

    init(set: WorkoutSet, number: Int? = nil) {
        self.set = set
        self.number = number
        _pain = State(initialValue: set.pain)
        _type = State(initialValue: set.painType)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            details
            Spacer(minLength: 4)
            PainChip(pain: $pain, type: $type, context: context)
        }
        .onChange(of: pain) { _, _ in save() }
        .onChange(of: type) { _, _ in save() }
        // A change made elsewhere (Edit, the bridge) comes back in.
        .onChange(of: set) { _, changed in
            if changed.pain != pain { pain = changed.pain }
            if changed.painType != type { type = changed.painType }
        }
    }

    private var context: String {
        let side = set.side == .both ? "" : ", \(Format.side(set.side).lowercased())"
        let which = set.isWarmup ? "Warm-up set" : number.map { "Set \($0)" } ?? "Set"
        return "\(which)\(side), \(set.exercise)"
    }

    /// Saves pain and how it feels together, and nothing else of the set.
    private func save() {
        var changed = set
        changed.pain = pain
        changed.painType = pain == nil ? nil : type
        if changed.pain != set.pain || changed.painType != set.painType { model.update(changed) }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The chip beside it shows the pain.
            Text(Format.summary({ var s = set; s.pain = nil; return s }()))
            let marks = [set.tag?.label, set.repsInReserve.map { "RIR \(Format.number($0))" }].compactMap { $0 }
            if !marks.isEmpty {
                Text(marks.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
            }
            if set.side != .both {
                Text("\(Format.side(set.side).lowercased()) side\(set.sideInferred == true ? ", inferred" : "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if set.isEstimate {
                Text("estimated from totals").font(.caption2).foregroundStyle(.secondary)
            } else if let peak = set.peakHeartRate {
                Text(set.averageHeartRate.map { "\(Int($0)) bpm average, \(Int(peak)) peak" } ?? "peak \(Int(peak)) bpm").font(.caption2).foregroundStyle(.secondary)
            }
            if !set.notes.isEmpty {
                Text(set.notes).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// One set of a finished workout in Edit: side, load × reps (or seconds), pain,
/// and a menu (tap the side chip's neighbour badge, or press and hold the row).
struct FinishedSetRow: View {
    @Environment(AppModel.self) private var model
    let set: WorkoutSet
    var number = 1
    @State private var draft: WorkoutSet
    @ScaledMetric(relativeTo: .body) private var loadWidth: CGFloat = 58
    @ScaledMetric(relativeTo: .body) private var repsWidth: CGFloat = 44

    init(set: WorkoutSet, number: Int = 1) {
        self.set = set
        self.number = number
        _draft = State(initialValue: set)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Menu {
                    menu
                } label: {
                    Text(draft.isWarmup ? "W" : "\(number)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(draft.isWarmup ? Color.orange : Color.primary)
                        .frame(width: 30, height: 30)
                        .background(draft.isWarmup ? Color.orange.opacity(0.15) : Color(.tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel(draft.isWarmup ? "Warm-up set, options" : "Set \(number), options")
                if draft.convention == .bodyweight {
                    Text("BW").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).frame(width: loadWidth)
                } else {
                    NumberField(title: draft.loadUnit.rawValue, value: $draft.loadValue, width: loadWidth)
                        .accessibilityLabel("Weight, \(draft.loadUnit == .lb ? "pounds" : "kilograms")")
                }
                Text("×").foregroundStyle(.secondary).accessibilityHidden(true)
                if draft.kind == .hold {
                    NumberField(title: "s", value: $draft.holdSeconds, width: repsWidth, decimal: false)
                        .accessibilityLabel("Seconds held")
                } else {
                    NumberField(title: "reps", value: $draft.reps, width: repsWidth, decimal: false)
                        .accessibilityLabel("Reps")
                }
                Spacer(minLength: 4)
                sideMenu
            }
            HStack(spacing: 6) {
                PainChip(pain: $draft.pain, type: $draft.painType, context: "Set")
                if draft.sideInferred == true && draft.side != .both {
                    Text("side inferred").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.borderless)
        .contextMenu { menu }
        .onChange(of: draft) { _, changed in model.update(changed) }
        .onChange(of: set) { _, changed in
            var mine = draft
            mine.updatedAt = changed.updatedAt
            if mine != changed { draft = changed }
        }
    }

    private var sideMenu: some View {
        Menu {
            Picker("Side", selection: $draft.side) {
                Text("Both sides").tag(Side.both)
                Text("Left").tag(Side.left)
                Text("Right").tag(Side.right)
            }
        } label: {
            HStack(spacing: 3) {
                Text(draft.side == .both ? "Both" : Format.side(draft.side))
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .accessibilityLabel("Side: \(Format.side(draft.side))")
    }

    @ViewBuilder private var menu: some View {
        Picker("Side", selection: $draft.side) {
            Text("Both sides").tag(Side.both)
            Text("Left").tag(Side.left)
            Text("Right").tag(Side.right)
        }
        Toggle(isOn: $draft.isWarmup) { Label("Warm-up", systemImage: "flame") }
        Picker(selection: $draft.kind) {
            Text("Reps").tag(SetKind.reps)
            Text("Isometric hold").tag(SetKind.hold)
        } label: { Label("Type", systemImage: "repeat") }
        .pickerStyle(.menu)
        Button(role: .destructive) { model.removeSet(id: set.id) } label: { Label("Delete", systemImage: "trash") }
    }
}

/// Title, notes, start and end of a finished workout.
struct WorkoutInfoEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Workout

    init(workout: Workout) { _draft = State(initialValue: workout) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.title)
                DatePicker("Started", selection: $draft.start)
                DatePicker("Ended", selection: Binding(get: { draft.end ?? draft.start }, set: { draft.end = $0 }),
                           in: draft.start...)
                Section("Notes") {
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...8)
                }
            }
            .navigationTitle("Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.update(draft)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
