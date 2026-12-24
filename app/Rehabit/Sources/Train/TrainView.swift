import RehabitCore
import SwiftUI

/// The Train tab: routines to start from, then the history as a list by week or
/// as a month. Search finds an exercise and opens its history. The + menu starts
/// an empty workout or a routine, or logs an activity.
struct TrainView: View {
    enum Mode: String, Hashable { case list, month }

    @Environment(AppModel.self) private var model
    @Environment(LiveWorkoutCoordinator.self) private var live
    /// At the accessibility text sizes the bar keeps a segmented control at its own
    /// small size, so the switch moves into the list where it grows with the text.
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var mode = Mode.list
    @State private var search = ""
    @State private var loggingActivity = false
    @State private var editingRoutine: Routine?
    /// The workout waiting for the person to confirm its deletion.
    @State private var pendingDelete: Workout?
    /// The workout just deleted, while the Undo banner shows.
    @State private var undoable: Workout?
    @State private var undoTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            SearchSwitch {
                main
            } results: {
                ExerciseSearchResults(search: search)
            }
            .searchable(text: $search, prompt: "Search exercises")
            .navigationTitle("Train")
            .toolbar {
                if !typeSize.isAccessibilitySize {
                    ToolbarItem(placement: .principal) { modePicker.fixedSize() }
                }
                ToolbarItem(placement: .topBarTrailing) { addMenu }
                ToolbarItem(placement: .topBarTrailing) { SettingsButton() }
            }
            .sheet(isPresented: $loggingActivity) { LogActivitySheet() }
            .sheet(item: $editingRoutine) { routine in
                RoutineEditor(routine: routine, isNew: !model.routines.contains { $0.id == routine.id })
            }
            // An alert rather than a confirmation dialog: on iOS 26 a dialog becomes a
            // popover pointing at the list, not at the row being deleted.
            .alert(pendingDelete.map { "Delete \($0.title)?" } ?? "", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                presenting: pendingDelete) { workout in
                Button("Delete", role: .destructive) { delete(workout) }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { workout in
                Text(keepsAfterDelete(workout) ? "It is kept in Recently deleted for 30 days."
                     : "Nothing was logged in it, so it is not kept.")
            }
            .safeAreaInset(edge: .bottom) {
                if let workout = undoable {
                    UndoBanner(title: workout.title) { undo(workout) }
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.default, value: undoable?.id)
        }
    }

    private var main: some View {
        // Counted once for the whole list, not once per row.
        let tallies = model.workoutTallies()
        return List {
            if typeSize.isAccessibilitySize {
                modePicker
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            Section {
                RoutineCardsRow { editingRoutine = $0 }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            } header: {
                Text("Routines")
            }
            switch mode {
            case .list:
                HistorySections(tallies: tallies, repeatWorkout: { live.repeatWorkout($0) },
                                delete: { pendingDelete = $0 })
            case .month:
                MonthSections(tallies: tallies)
            }
        }
        .listSectionSpacing(.compact)
    }

    private var modePicker: some View {
        Picker("History", selection: $mode) {
            Text("List").tag(Mode.list)
            Text("Month").tag(Mode.month)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("train-mode")
    }

    private var addMenu: some View {
        Menu {
            Button("Empty workout", systemImage: "plus") { live.startEmpty() }
            if model.routines.isEmpty {
                Button("New routine…", systemImage: "list.bullet.clipboard") {
                    editingRoutine = Routine(name: "", items: [])
                }
            } else {
                Menu("From routine…", systemImage: "list.bullet.clipboard") {
                    ForEach(model.routines) { routine in
                        Button(routine.name) { live.start(routine: routine) }
                    }
                }
            }
            Button("Log activity", systemImage: "figure.pickleball") { loggingActivity = true }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("Start or log")
        .accessibilityIdentifier("train-add")
    }

    /// A workout with anything logged in it goes to Recently deleted; an empty one does not.
    private func keepsAfterDelete(_ workout: Workout) -> Bool {
        workout.activity != nil || (model.workoutTallies()[workout.id]?.hasLogged ?? false)
    }

    private func delete(_ workout: Workout) {
        pendingDelete = nil
        let kept = keepsAfterDelete(workout)
        model.deleteWorkout(workout)
        undoTask?.cancel()
        guard kept else { undoable = nil; return }
        undoable = workout
        UIAccessibility.post(notification: .announcement, argument: "Deleted \(workout.title). Undo is available.")
        // Longer with VoiceOver on, so there is time to reach the button.
        let seconds: Double = UIAccessibility.isVoiceOverRunning ? 20 : 6
        undoTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if undoable?.id == workout.id { undoable = nil }
        }
    }

    private func undo(_ workout: Workout) {
        undoTask?.cancel()
        undoable = nil
        model.restoreWorkout(id: workout.id)
    }
}

/// Shows the search results while the search field is in use, and the screen otherwise.
/// `isSearching` can only be read below the view that is `.searchable`.
private struct SearchSwitch<Main: View, Results: View>: View {
    @Environment(\.isSearching) private var isSearching
    @ViewBuilder var main: () -> Main
    @ViewBuilder var results: () -> Results

    var body: some View {
        if isSearching { results() } else { main() }
    }
}

/// Every exercise done, most recent first, narrowed by the search text. Each opens its history.
private struct ExerciseSearchResults: View {
    @Environment(AppModel.self) private var model
    let search: String

    var body: some View {
        let text = search.trimmingCharacters(in: .whitespaces)
        let uses = model.exerciseUses().filter { text.isEmpty || $0.name.localizedCaseInsensitiveContains(text) }
        List {
            Section {
                ForEach(uses) { use in
                    NavigationLink {
                        ExerciseHistoryView(exercise: use.name)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(use.name)
                            Text("\(Format.count(use.sessions, "session")) · last \(Format.day(use.last))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                if text.isEmpty && !uses.isEmpty { Text("Exercises") }
            }
        }
        .overlay {
            if uses.isEmpty {
                if text.isEmpty {
                    ContentUnavailableView("No exercises yet", systemImage: "dumbbell")
                } else {
                    ContentUnavailableView.search(text: text)
                }
            }
        }
    }
}
