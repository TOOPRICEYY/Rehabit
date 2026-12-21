import RehabitCore
import SwiftUI
import UIKit

/// What the exercise picker was opened for.
enum PickerPurpose: Identifiable {
    case add
    case replace(String)
    var id: String {
        switch self {
        case .add: return "add"
        case .replace(let name): return "replace|" + name
        }
    }
}

struct ActiveWorkoutView: View {
    @Environment(AppModel.self) var model
    /// Called when the workout is finished or discarded, with the pain checks due right away.
    let onClose: ([PainCheck]) -> Void
    @State private var title = ""
    @State var picker: PickerPurpose?
    @State private var confirmingDiscard = false
    @State private var confirmingUnfinished = false
    @State private var confirmingHold = false
    @State private var keyboardUp = false
    @State var scrollTo: String?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section {
                    TextField("Workout name", text: $title)
                        .font(.headline)
                        .onChange(of: title) { _, name in model.renameActive(name) }
                }
                ExpectedPainSection()
                let blocks = model.activeBlocks
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                    ExerciseCard(block: block, isFirst: index == 0, isLast: index == blocks.count - 1) {
                        picker = .replace(block.exercise)
                    }
                    .id(block.id)
                }
                if blocks.isEmpty {
                    Section {
                        Text("Add the first exercise from the button below. One-sided exercises are logged left and right on the same line.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listSectionSpacing(.compact)
            // A newly added exercise is brought into view.
            .onChange(of: model.activeBlocks.map(\.id)) { old, new in
                if let added = new.first(where: { !old.contains($0) }) {
                    withAnimation { proxy.scrollTo(added, anchor: .top) }
                }
            }
            // Picking an exercise already in the workout adds a round to its card: show it.
            .onChange(of: scrollTo) { _, target in
                guard let target else { return }
                withAnimation { proxy.scrollTo(target, anchor: .bottom) }
                scrollTo = nil
            }
            }
            .navigationTitle("Workout")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardStepBar()
            .scrollDismissesKeyboard(.interactively)
            // While typing, the keyboard's own bar (steps and Done) takes this place.
            .safeAreaInset(edge: .bottom) { if !keyboardUp { bottomBar } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
            .onChange(of: model.rest) { _, rest in RestNotice.schedule(rest) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Puts the workout away; it stays above the tab bar until finished.
                    Button {
                        dismissKeyboard()
                        model.renameActive(title)
                        onClose([])
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel("Minimise")
                    .accessibilityHint("The workout keeps going above the tab bar")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Discard workout", systemImage: "trash", role: .destructive) { confirmingDiscard = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") {
                        // Close the keyboard first so a field still being typed in hands over its value.
                        dismissKeyboard()
                        model.renameActive(title)
                        if model.holdRun != nil { confirmingHold = true } else { askUnfinishedOrFinish() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog("A hold is still being timed", isPresented: $confirmingHold, titleVisibility: .visible) {
                Button("Stop it and save the hold") { model.stopHold(); askUnfinishedOrFinish() }
                Button("Finish without it", role: .destructive) { model.cancelHold(); askUnfinishedOrFinish() }
            } message: {
                Text("Finishing now would leave the hold unsaved.")
            }
            // With nothing marked done, the rows listed are only those laid out from last time
            // and never changed; once a set is marked, it is every set not marked.
            .confirmationDialog(model.usesDoneMarks
                                ? "\(Format.count(model.unfinishedSets.count, "set")) not marked done"
                                : "\(Format.count(model.unfinishedSets.count, "set")) laid out and not changed",
                                isPresented: $confirmingUnfinished, titleVisibility: .visible) {
                Button(model.usesDoneMarks ? "Keep them" : "Keep them as last time") { finish(removing: false) }
                Button(model.usesDoneMarks ? "Remove them" : "Leave them out", role: .destructive) { finish(removing: true) }
            } message: {
                if model.usesDoneMarks {
                    Text("Rows laid out from last time and never touched are left out either way.")
                }
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmingDiscard) {
                Button("Discard workout", role: .destructive) {
                    model.discardWorkout()
                    onClose([])
                }
            }
            .sheet(item: $picker) { purpose in
                switch purpose {
                case .add:
                    ExercisePickerView(title: "Add exercise") { exercise, mode in
                        model.addExercise(exercise, mode: mode)
                        picker = nil
                        scrollTo = exercise.name
                    }
                case .replace(let name):
                    ExercisePickerView(title: "Replace \(name)") { exercise, _ in
                        model.replaceExercise(name, with: exercise)
                        picker = nil
                    }
                }
            }
            // "Workout" is the stand-in name: show it as the placeholder, so typing replaces it.
            .onAppear { title = model.active.map { $0.title == "Workout" ? "" : $0.title } ?? "" }
        }
    }

    private func askUnfinishedOrFinish() {
        if !model.unfinishedSets.isEmpty { confirmingUnfinished = true } else { finish(removing: false) }
    }

    private func finish(removing: Bool) {
        RestNotice.schedule(nil)
        onClose(model.finishWorkout(removingUnfinished: removing))
    }

}

func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
