import Foundation

/// Sets a watch recorded with no side, for a movement the session logged by
/// hand at the same time has on one side only. They are probably the other
/// side. A proposal: nothing changes until the person agrees.
public struct OverlapProposal: Identifiable, Equatable, Sendable {
    public let watchWorkoutID: String
    /// The watch's name for the exercise.
    public let exercise: String
    public let setIDs: [String]
    /// The side proposed for them: the one the logged session did not do.
    public let side: Side
    /// What was logged by hand, and on which side.
    public let loggedExercise: String
    public let loggedSide: Side
    public var id: String { watchWorkoutID + "|" + exercise }
}

/// Watch sets of a movement the logged session already has on the same
/// sides: possibly the same work recorded twice.
public struct RepeatedSets: Identifiable, Equatable, Sendable {
    public let watchWorkoutID: String
    public let exercise: String
    public let setIDs: [String]
    public let loggedExercise: String
    public var id: String { watchWorkoutID + "|" + exercise }
}

/// A watch session and a session logged by hand in the same visit to the gym.
public struct SessionOverlap: Identifiable, Equatable, Sendable {
    public let watch: Workout
    public let logged: Workout
    public let proposals: [OverlapProposal]
    public let repeated: [RepeatedSets]
    public var id: String { watch.id + "|" + logged.id }
}

/// Two sessions with no sets that are probably one: the same game recorded by
/// the watch and also logged by hand, or read from two sources. While both are
/// held the load is counted once, from `counted`.
public struct ActivityOverlap: Identifiable, Equatable, Sendable {
    /// The one whose load counts: the watch's, else the one with more recorded about it.
    public let counted: Workout
    public let other: Workout
    /// What both count as.
    public let pattern: String
    public var id: String { counted.id + "|" + other.id }
}

extension AppModel {
    /// Sessions with no sets that count as the same activity and share most of
    /// their time. Newest first. A pair the person kept as two is not listed,
    /// and then both count.
    public var activityOverlaps: [ActivityOverlap] {
        if let held = loadCache.overlaps, held.revision == revision { return held.pairs }
        let pairs = findActivityOverlaps()
        loadCache.overlaps = (revision, pairs)
        return pairs
    }

    private func findActivityOverlaps() -> [ActivityOverlap] {
        let sessions = workouts.compactMap { workout -> (workout: Workout, pattern: String)? in
            guard let pattern = countedPattern(workout) else { return nil }
            return (workout, pattern)
        }.sorted { ($0.workout.start, $0.workout.id) < ($1.workout.start, $1.workout.id) }
        var out: [ActivityOverlap] = [], taken = Set<String>(), stoodFor: [String: [Workout]] = [:]
        func kept(_ a: Workout, _ b: Workout) -> Bool {
            (a.overlapsKept ?? []).contains(b.id) || (b.overlapsKept ?? []).contains(a.id)
        }
        for (i, a) in sessions.enumerated() where !taken.contains(a.workout.id) {
            let aEnd = a.workout.end ?? a.workout.start
            for b in sessions[(i + 1)...] {
                guard b.workout.start < aEnd else { break }          // in start order: nothing later overlaps
                guard b.pattern == a.pattern, !taken.contains(b.workout.id) else { continue }
                let bEnd = b.workout.end ?? b.workout.start
                let shared = min(aEnd, bEnd).timeIntervalSince(max(a.workout.start, b.workout.start))
                let shorter = min(aEnd.timeIntervalSince(a.workout.start), bEnd.timeIntervalSince(b.workout.start))
                // Most of the shorter one inside the other: back-to-back games are two games.
                guard shorter > 0, shared >= shorter / 2 else { continue }
                if kept(a.workout, b.workout) { continue }
                let first = AppModel.richer(a.workout, than: b.workout)
                let counted = first ? a.workout : b.workout, other = first ? b.workout : a.workout
                // Two sessions the person kept as two are not both the same
                // session as a third record: it stands for one of them only.
                if (stoodFor[counted.id] ?? []).contains(where: { kept($0, other) }) { continue }
                out.append(ActivityOverlap(counted: counted, other: other, pattern: a.pattern))
                stoodFor[counted.id, default: []].append(other)
                taken.insert(other.id)
                if !first { break }
            }
        }
        return out.sorted { $0.counted.start > $1.counted.start }
    }

    /// Whether `a` is the better record of a session than `b`: from the watch,
    /// then with a step count, then with a heart rate, then the longer, then the earlier id.
    static func richer(_ a: Workout, than b: Workout) -> Bool {
        func rank(_ w: Workout) -> (Int, Int, Int, Double) {
            (isFromWatch(w) ? 1 : 0, w.activity?.steps != nil ? 1 : 0, w.activity?.averageHeartRate != nil ? 1 : 0, w.minutes ?? 0)
        }
        let x = rank(a), y = rank(b)
        return x != y ? x > y : a.id < b.id
    }

    /// Keeps both sessions of a pair as two: both count, and it is not asked about again.
    public func keep(_ overlap: ActivityOverlap) {
        guard var counted = workouts.first(where: { $0.id == overlap.counted.id }) else { return }
        var kept = counted.overlapsKept ?? []
        guard !kept.contains(overlap.other.id) else { return }
        kept.append(overlap.other.id)
        counted.overlapsKept = kept
        update(counted)
    }

    /// Sessions this close together are one visit: a watch started a little
    /// before or stopped a little after the log on the phone.
    static let sameVisit: TimeInterval = 15 * 60

    public static func isFromWatch(_ workout: Workout) -> Bool { workout.id.hasPrefix(GarminSource.sourceName + ":") }

    /// Watch sessions that share a gym visit with a logged one and have
    /// something to settle: sets with no side that are probably the other
    /// side, or sets that may be the same work twice. Newest first. A pair
    /// the person has looked at and kept as it is does not come back.
    public var sessionOverlaps: [SessionOverlap] {
        let watches = workouts.filter(AppModel.isFromWatch), logged = workouts.filter { !AppModel.isFromWatch($0) }
        guard !watches.isEmpty, !logged.isEmpty else { return [] }
        var out: [SessionOverlap] = []
        for watch in watches {
            let from = watch.start.addingTimeInterval(-AppModel.sameVisit)
            let to = (watch.end ?? watch.start).addingTimeInterval(AppModel.sameVisit)
            for other in logged where other.start <= to && (other.end ?? other.start) >= from
                && !(watch.overlapsKept ?? []).contains(other.id) {
                let mine = sets(of: other).filter { $0.pattern != nil && !$0.isBlank }
                var proposals: [OverlapProposal] = [], repeated: [RepeatedSets] = []
                for block in ExerciseBlock.blocks(sets(of: watch)) {
                    guard let pattern = block.sample?.pattern else { continue }
                    let same = mine.filter { $0.pattern == pattern }
                    guard let example = same.first else { continue }
                    let sides = Set(same.flatMap(\.side.bodySides))
                    // Only sets whose side nobody chose: a side set by hand is the person's.
                    let open = block.sets.filter { $0.side == .both && $0.sideInferred != false }
                    if sides.count == 1, let side = sides.first, !open.isEmpty {
                        proposals.append(OverlapProposal(
                            watchWorkoutID: watch.id, exercise: block.exercise, setIDs: open.map(\.id),
                            side: side == .left ? .right : .left, loggedExercise: example.exercise, loggedSide: side))
                    } else {
                        let twice = block.sets.filter { Set($0.side.bodySides).isSubset(of: sides) }
                        if !twice.isEmpty {
                            repeated.append(RepeatedSets(watchWorkoutID: watch.id, exercise: block.exercise,
                                                         setIDs: twice.map(\.id), loggedExercise: example.exercise))
                        }
                    }
                }
                if !proposals.isEmpty || !repeated.isEmpty {
                    out.append(SessionOverlap(watch: watch, logged: other, proposals: proposals, repeated: repeated))
                }
            }
        }
        return out.sorted { $0.watch.start > $1.watch.start }
    }

    /// Files the watch's sets under the side proposed. The side is then the
    /// person's choice, and no rule changes it again.
    public func accept(_ proposals: [OverlapProposal]) {
        var changed: [WorkoutSet] = []
        for proposal in proposals {
            for var set in allSets where proposal.setIDs.contains(set.id) && set.side != proposal.side {
                set.side = proposal.side
                set.sideInferred = false
                set.updatedAt = now()
                changed.append(set)
            }
        }
        guard !changed.isEmpty else { return }
        attempt { try store.saveAll(changed) }
        reload()
    }

    /// Removes watch sets that were the same work as sets logged by hand.
    public func remove(_ repeated: RepeatedSets) {
        for id in repeated.setIDs { removeSet(id: id) }
        reload()
    }

    /// Keeps a pair of sessions as they are: both count, and it is not asked about again.
    public func keep(_ overlap: SessionOverlap) {
        guard var watch = workouts.first(where: { $0.id == overlap.watch.id }) else { return }
        var kept = watch.overlapsKept ?? []
        guard !kept.contains(overlap.logged.id) else { return }
        kept.append(overlap.logged.id)
        watch.overlapsKept = kept
        update(watch)
    }
}
