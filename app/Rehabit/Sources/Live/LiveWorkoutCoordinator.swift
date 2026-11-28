import Observation
import RehabitCore
import SwiftUI

/// Starts, shows and finishes the live workout from anywhere in the app. Held by
/// the root view, so any screen can start a routine or resume the one in progress
/// and the finish flow (the Session done sheet) runs in one place.
@MainActor
@Observable
final class LiveWorkoutCoordinator {
    /// The live workout screen is showing.
    var isPresented = false
    /// A start was asked for while another workout is in progress.
    var blockedStart: PendingStart?
    /// The finished workout waiting for its Session done sheet (after the live screen has closed).
    var finished: Workout?
    /// The finished workout the Session done sheet is showing for.
    var reviewing: Workout?
    /// The live workout's id, so it can be found once finished.
    private var liveID: String?

    enum PendingStart: Identifiable {
        case empty, routine(Routine), repeating(Workout)
        var id: String {
            switch self {
            case .empty: "empty"
            case .routine(let r): "routine:" + r.id
            case .repeating(let w): "repeat:" + w.id
            }
        }
    }

    private weak var model: AppModel?

    func attach(_ model: AppModel) { self.model = model }

    /// Shows the workout in progress.
    func resume() {
        guard model?.active != nil else { return }
        liveID = model?.active?.id
        isPresented = true
    }

    func startEmpty() { start(.empty) }
    func start(routine: Routine) { start(.routine(routine)) }
    func repeatWorkout(_ workout: Workout) { start(.repeating(workout)) }

    func start(_ what: PendingStart) {
        guard let model else { return }
        guard model.active == nil else { blockedStart = what; return }
        let started: Bool
        switch what {
        case .empty: model.startWorkout(); started = true
        case .routine(let routine): started = model.startWorkout(from: routine)
        case .repeating(let workout): started = model.startWorkout(repeating: workout)
        }
        guard started else { return }
        RestNotice.askPermissionIfNeeded()
        liveID = model.active?.id
        isPresented = true
    }

    /// The person chose to throw away the workout in progress and start the new one.
    func discardAndStart(_ what: PendingStart) {
        model?.discardWorkout()
        blockedStart = nil
        start(what)
    }

    /// Called by the live screen when it closes, finished or discarded.
    func closed() {
        isPresented = false
        if let model, let liveID, let done = model.workouts.first(where: { $0.id == liveID && $0.end != nil }) {
            finished = done
        }
        liveID = nil
    }

    /// Called once the live screen has finished closing: the Session done sheet
    /// can only open after it, or the system ignores it.
    func liveScreenGone() {
        if let finished { reviewing = finished; self.finished = nil }
    }
}
