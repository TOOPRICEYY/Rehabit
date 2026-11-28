import Foundation

/// What one finished workout holds, for its row in the history: worked out for
/// every workout in one pass over the stored sets, not with `sets(of:)` per row.
public struct WorkoutTally: Equatable, Sendable {
    /// Different exercises in it.
    public var exercises = 0
    /// Sets that are not warm-ups, the same count as the week's working sets.
    public var sets = 0
    /// True when any set has something in it (a count, pain, a note or a done mark).
    public var hasLogged = false

    public init(exercises: Int = 0, sets: Int = 0, hasLogged: Bool = false) {
        self.exercises = exercises; self.sets = sets; self.hasLogged = hasLogged
    }
}

/// One exercise of the history: how many finished sessions had it and the last day it was done.
public struct ExerciseUse: Equatable, Sendable, Identifiable {
    public let name: String
    public let sessions: Int
    public let last: Day
    public var id: String { name }
}

extension AppModel {
    /// Every finished workout's tally, by workout id. Workouts with no sets are not in it.
    public func workoutTallies() -> [String: WorkoutTally] {
        let finished = Set(workouts.map(\.id))
        var tallies: [String: WorkoutTally] = [:]
        var names: [String: Set<String>] = [:]
        for set in storedSets where finished.contains(set.workoutID) {
            var tally = tallies[set.workoutID] ?? WorkoutTally()
            if !set.isWarmup { tally.sets += 1 }
            if !set.isBlank { tally.hasLogged = true }
            if names[set.workoutID, default: []].insert(set.exercise).inserted { tally.exercises += 1 }
            tallies[set.workoutID] = tally
        }
        return tallies
    }

    /// Every exercise done in a finished workout, the most recently done first
    /// (by name on the same day). One pass over the stored sets.
    public func exerciseUses() -> [ExerciseUse] {
        var days: [String: Day] = [:]
        for workout in workouts { days[workout.id] = workout.startDay }
        var seen: [String: (workouts: Set<String>, last: Day)] = [:]
        for set in storedSets {
            guard let day = days[set.workoutID] else { continue }
            var entry = seen[set.exercise] ?? ([], day)
            entry.workouts.insert(set.workoutID)
            entry.last = max(entry.last, day)
            seen[set.exercise] = entry
        }
        return seen.map { ExerciseUse(name: $0.key, sessions: $0.value.workouts.count, last: $0.value.last) }
            .sorted { ($0.last, $1.name) > ($1.last, $0.name) }
    }
}
