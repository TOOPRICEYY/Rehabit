import Foundation

/// What becomes of one exercise of a watch's session when it is merged into a
/// workout logged by hand.
public enum MergeChoice: Hashable, Sendable {
    /// The same work as sets already logged: the logged ones stand.
    case logged
    /// Not kept in the merged workout.
    case leaveOut
    /// Only the watch has it: its sets are added, on this side.
    case add(Side)
}

public struct MergeItem: Identifiable, Equatable, Sendable {
    /// The watch's name for the exercise.
    public let exercise: String
    public let setIDs: [String]
    /// The logged exercise with the same movement, if there is one, and the sides it was logged on.
    public let loggedExercise: String?
    public let loggedSides: [Side]
    /// The title of the workout it was logged in, when that is another one of the same visit.
    public var loggedIn: String? = nil
    public var choice: MergeChoice
    public var id: String { exercise }
}

/// A strength session from the watch and a workout logged by hand that are one
/// session, and what the merge would do. Nothing changes until it is merged.
public struct WatchMerge: Identifiable, Equatable, Sendable {
    public let watch: Workout
    public let logged: Workout
    /// Other workouts logged while the watch recorded this one session.
    public var also: [Workout] = []
    public var items: [MergeItem]
    public var id: String { watch.id + ">" + logged.id }
    /// True when merging adds no set: all the watch brings is time and heart rate.
    public var addsNothing: Bool { items.allSatisfy { if case .add = $0.choice { return false } else { return true } } }
}

/// A logged workout keeps everything entered in it. The watch's session is not
/// deleted but folded into it: hidden, no longer counted, and brought back whole
/// by separating the two. Its heart rate is read beside the logged sets.
extension AppModel {
    /// Logged in Rehabit itself: ids from another source name it ("hevy:…").
    static func isNative(_ workout: Workout) -> Bool { !workout.id.contains(":") }

    /// Watch sessions that share at least half their time with a workout logged
    /// here. Newest first. One the person chose to keep apart is not offered.
    public var mergeOffers: [WatchMerge] {
        let native = workouts.filter { AppModel.isNative($0) && $0.activity == nil }
        guard !native.isEmpty else { return [] }
        return workouts.filter { AppModel.isFromWatch($0) && $0.activity == nil }.compactMap { watch in
            // Of two logged during one recording, the longer.
            let best = native.filter { !(watch.overlapsKept ?? []).contains($0.id) && AppModel.sharedPart(watch, $0) >= 0.5 }
                .max { (AppModel.sharedSeconds(watch, $0), $1.id) < (AppModel.sharedSeconds(watch, $1), $0.id) }
            return best.map { mergeOffer(watch: watch, logged: $0) }
        }.sorted { $0.watch.start > $1.watch.start }
    }

    /// Pairs from one visit with something to settle that are not offered to be merged.
    public var otherOverlaps: [SessionOverlap] {
        let offered = Set(mergeOffers.map(\.watch.id))
        return sessionOverlaps.filter { !offered.contains($0.watch.id) }
    }

    /// The time two sessions share, as a part of the shorter one.
    static func sharedPart(_ a: Workout, _ b: Workout) -> Double {
        let shorter = min((a.end ?? a.start).timeIntervalSince(a.start), (b.end ?? b.start).timeIntervalSince(b.start))
        return shorter > 0 ? sharedSeconds(a, b) / shorter : 0
    }

    static func sharedSeconds(_ a: Workout, _ b: Workout) -> TimeInterval {
        max(0, min(a.end ?? a.start, b.end ?? b.start).timeIntervalSince(max(a.start, b.start)))
    }

    /// Sessions this one could be merged with by hand: the other kind (from the
    /// watch, or logged), begun within three hours of it. The closest in time first.
    public func mergePartners(for workout: Workout) -> [Workout] {
        guard workout.activity == nil, workout.end != nil else { return [] }
        let watch = AppModel.isFromWatch(workout)
        return workouts.filter {
            $0.activity == nil && AppModel.isFromWatch($0) != watch && abs($0.start.timeIntervalSince(workout.start)) <= 3 * 3600
        }.sorted {
            (-AppModel.sharedPart($0, workout), abs($0.start.timeIntervalSince(workout.start)))
                < (-AppModel.sharedPart($1, workout), abs($1.start.timeIntervalSince(workout.start)))
        }
    }

    /// What merging two sessions would do, for the person to look over: an
    /// exercise in both is counted once, as logged; one the watch alone has is
    /// added; sets with other weights than a one-sided log are taken to be the other side.
    public func mergeOffer(watch: Workout, logged: Workout) -> WatchMerge {
        // What another workout of the visit holds is logged too, and must not be added here.
        let also = workouts.filter {
            $0.id != logged.id && $0.activity == nil && !AppModel.isFromWatch($0)
                && !(watch.overlapsKept ?? []).contains($0.id) && AppModel.sharedPart(watch, $0) >= 0.5
        }.sorted { $0.start < $1.start }
        let mine = ([logged] + also).flatMap { sets(of: $0) }.filter { !$0.isBlank }
        let items = ExerciseBlock.blocks(sets(of: watch)).map { block -> MergeItem in
            let name = AppModel.normal(block.exercise), pattern = block.sample?.pattern
            let same = mine.filter { AppModel.normal($0.exercise) == name || (pattern != nil && $0.pattern == pattern) }
            let sides = Set(same.flatMap(\.side.bodySides))
            let choice: MergeChoice
            if same.isEmpty {
                // Sets the watch could not name say nothing the log does not.
                choice = pattern == nil ? .leaveOut : .add(Set(block.sets.map(\.side)).count == 1 ? block.sets[0].side : .both)
            } else if sides.count == 1, let side = sides.first, block.sets.allSatisfy({ $0.side == .both && $0.sideInferred != false }),
                      !AppModel.sameWeights(block.sets, same) {
                choice = .add(side == .left ? .right : .left)
            } else if Set(block.sets.flatMap(\.side.bodySides)).isDisjoint(with: sides) {
                choice = .add(block.sets[0].side)
            } else {
                choice = .logged
            }
            // With more than one workout in the recording, always say which one has it.
            let home = same.contains { $0.workoutID == logged.id } ? logged : also.first { $0.id == same.first?.workoutID }
            let elsewhere = also.isEmpty && home?.id == logged.id ? nil : home
            return MergeItem(exercise: block.exercise, setIDs: block.sets.map(\.id), loggedExercise: same.first?.exercise,
                             loggedSides: Side.allCases.filter { side in same.contains { $0.side == side } },
                             loggedIn: elsewhere?.title, choice: choice)
        }
        return WatchMerge(watch: watch, logged: logged, also: also, items: items)
    }

    /// Whether the watch's weights are ones that were logged, or are not known.
    private static func sameWeights(_ watch: [WorkoutSet], _ logged: [WorkoutSet]) -> Bool {
        func kg(_ set: WorkoutSet) -> Double? { set.loadValue.flatMap { $0 > 0 ? $0 * set.loadUnit.kilograms : nil } }
        let known = logged.compactMap(kg)
        return watch.compactMap(kg).allSatisfy { load in known.contains { abs($0 - load) <= max(0.3, load * 0.025) } }
    }

    /// The id of a watch's set added to a workout: it names both, so separating finds it.
    private static func addedID(_ set: String, to workout: String) -> String { workout + ":from:" + set }

    /// Folds the watch's session into the logged one.
    public func merge(_ offer: WatchMerge) {
        guard var watch = workouts.first(where: { $0.id == offer.watch.id }),
              let logged = workouts.first(where: { $0.id == offer.logged.id }), watch.id != logged.id else { return }
        let theirs = Dictionary(sets(of: watch).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var chosen: [(set: WorkoutSet, side: Side)] = [], sides: [String: Side] = [:]
        for item in offer.items {
            guard case .add(let side) = item.choice else { continue }
            sides[item.exercise] = side
            chosen += item.setIDs.compactMap { theirs[$0] }.map { ($0, side) }
        }
        let added = copies(chosen, to: logged)
        let also = offer.also.map(\.id).filter { id in id != logged.id && workouts.contains { $0.id == id } }
        watch.mergedInto = logged.id
        watch.mergedAlso = also.isEmpty ? nil : also
        watch.mergedAdded = sides.isEmpty ? nil : sides
        watch.updatedAt = now()
        attempt {
            // The sets first: a failure between the two leaves nothing missing.
            try store.saveAll(added)
            try store.save(watch)
        }
        reload()
        for id in [logged.id] + also { fillHeartRates(of: id) }
    }

    /// The watch's sets as sets of a logged workout, after those it has.
    private func copies(_ chosen: [(set: WorkoutSet, side: Side)], to logged: Workout) -> [WorkoutSet] {
        let first = (sets(of: logged).map(\.position).max() ?? -1) + 1
        return chosen.enumerated().map { index, one in
            var set = one.set
            set.id = AppModel.addedID(set.id, to: logged.id)
            set.workoutID = logged.id; set.workoutDay = logged.startDay; set.position = first + index
            if set.side != one.side { set.side = one.side; set.sideInferred = false }
            set.updatedAt = now()
            return set
        }
    }

    /// A merged session's own sets were read after the merge, in place of those
    /// spread from its totals: the ones it added are taken again from them, with
    /// the sides chosen then. Left alone once pain was noted on one.
    func readdSets(of watchID: String) {
        guard let watch = mergedSessions.first(where: { $0.id == watchID }), let sides = watch.mergedAdded,
              let logged = workouts.first(where: { $0.id == watch.mergedInto }) else { return }
        let old = sets(of: logged).filter { $0.id.hasPrefix(AppModel.addedID(watchID + ":", to: logged.id)) }
        guard !old.isEmpty, old.allSatisfy({ $0.isEstimate && $0.pain == nil }) else { return }
        let names = Dictionary(sides.map { (AppModel.normal($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        let patterns = Dictionary(old.compactMap { set in set.pattern.map { ($0, set.side) } }, uniquingKeysWith: { a, _ in a })
        attempt {
            let chosen = try store.all(WorkoutSet.self, parent: watchID).sorted { $0.position < $1.position }.compactMap { set in
                (names[AppModel.normal(set.exercise)] ?? set.pattern.flatMap { patterns[$0] }).map { (set: set, side: $0) }
            }
            guard !chosen.isEmpty else { return }
            try store.replaceSets(old.map(\.id), with: copies(chosen, to: logged), at: now())
        }
        reload()
    }

    /// The watch sessions a workout is merged with, earliest first.
    public func merged(into workout: Workout) -> [Workout] {
        mergedSessions.filter { $0.mergedInto == workout.id || ($0.mergedAlso ?? []).contains(workout.id) }.sorted { $0.start < $1.start }
    }

    /// Takes a merged watch session out again: it returns as it was, the sets it
    /// brought leave the logged workout, and so do the heart rates it gave.
    public func separate(_ watch: Workout) {
        guard var watch = mergedSessions.first(where: { $0.id == watch.id }), let target = watch.mergedInto else { return }
        let all = [target] + (watch.mergedAlso ?? [])
        watch.mergedInto = nil; watch.mergedAlso = nil; watch.mergedAdded = nil
        watch.overlapsKept = (watch.overlapsKept ?? []) + all.filter { !(watch.overlapsKept ?? []).contains($0) }
        watch.updatedAt = now()
        attempt {
            try store.save(watch)
            for set in allSets where set.id.hasPrefix(AppModel.addedID(watch.id + ":", to: target)) {
                try store.delete(WorkoutSet.self, id: set.id, at: now())
            }
        }
        reload()
        for id in all { fillHeartRates(of: id) }
    }

    /// Keeps two sessions apart: both count, and merging them is not offered again.
    public func keepApart(_ offer: WatchMerge) {
        guard var watch = workouts.first(where: { $0.id == offer.watch.id }),
              !(watch.overlapsKept ?? []).contains(offer.logged.id) else { return }
        watch.overlapsKept = (watch.overlapsKept ?? []) + [offer.logged.id] + offer.also.map(\.id)
        update(watch)
    }

    /// Merges what needs no choice, when the person asked for that in Settings.
    func mergeWhatIsClear() {
        guard profile.mergesWatchSessions else { return }
        for offer in mergeOffers where offer.addsNothing { merge(offer) }
    }

    // MARK: Heart rate

    /// The heart rate recorded for a workout: its own, or those of the watch
    /// sessions merged into it.
    public func heartTraces(for workout: Workout) -> [HeartTrace] {
        _ = revision
        return ([workout] + merged(into: workout)).compactMap { trace(of: $0, during: workout) }.filter { !$0.bpm.isEmpty }
    }

    /// What a session recorded during a workout: all of it, unless more than one
    /// workout was logged meanwhile. Then the part around this one.
    private func trace(of session: Workout, during workout: Workout) -> HeartTrace? {
        guard let trace = (try? store.find(HeartTrace.self, id: HeartTrace.id(for: session.id))) ?? nil else { return nil }
        guard !(session.mergedAlso ?? []).isEmpty, let end = workout.end else { return trace }
        return trace.part(from: workout.start.addingTimeInterval(-60), to: end.addingTimeInterval(60))
    }

    /// Whether a merged session's file has yet to be read for its heart rate.
    public func awaitsHeartRate(_ workout: Workout) -> Bool {
        _ = revision
        return merged(into: workout).contains { !hasTrace($0.id) }
    }

    func hasTrace(_ workoutID: String) -> Bool {
        ((try? store.find(HeartTrace.self, id: HeartTrace.id(for: workoutID))) ?? nil) != nil
    }

    /// Reads the heart rate of each logged set out of the merged traces.
    func fillHeartRates(of workoutID: String) {
        guard let workout = workouts.first(where: { $0.id == workoutID }) else { return }
        var traces = merged(into: workout).compactMap { trace(of: $0, during: workout) }
        let all = sets(of: workout), logged = all.filter { !$0.id.hasPrefix(workoutID + ":from:") }
        // A set the watch alone has (the other arm's, say) is never the time of a logged one.
        for set in all where set.id.hasPrefix(workoutID + ":from:") {
            guard let seconds = set.durationSeconds else { continue }
            for i in traces.indices {
                guard let own = traces[i].sets.firstIndex(where: {
                    abs($0.seconds - seconds) < 0.01 && $0.reps.map(Double.init) == set.reps && $0.rest == set.restAfterSeconds
                }) else { continue }
                traces[i].sets.remove(at: own)
                break
            }
        }
        let found = SetTiming.match(logged, traces: traces)
        var changed: [WorkoutSet] = []
        for var set in logged {
            let timing = found[set.id]
            set.averageHeartRate = timing?.average; set.peakHeartRate = timing?.peak
            set.durationSeconds = timing?.seconds; set.restAfterSeconds = timing?.rest
            guard set != allSets.first(where: { $0.id == set.id }) else { continue }
            set.updatedAt = now()
            changed.append(set)
        }
        guard !changed.isEmpty else { return }
        attempt { try store.saveAll(changed) }
        reload()
    }
}

/// Finds when each logged set was done in what the watch recorded.
enum SetTiming {
    struct Timing: Equatable {
        var average: Double?
        var peak: Double?
        /// Only from a set the watch timed itself.
        var seconds: Double?
        var rest: Double?
    }

    private struct Timed { let start: Date; let end: Date; let set: HeartTrace.TimedSet }

    /// How late or early a set may be marked done after the watch says it ended.
    static let late: TimeInterval = 90, early: TimeInterval = 30
    /// With no set timed by the watch: the time before the mark taken as the set,
    /// and after it, since heart rate goes on rising for a while.
    static let before: TimeInterval = 45, after: TimeInterval = 15

    static func match(_ logged: [WorkoutSet], traces: [HeartTrace]) -> [String: Timing] {
        guard !traces.isEmpty else { return [:] }
        let done = logged.filter { !$0.isBlank }.sorted {
            ($0.completedAt ?? .distantPast, $0.position) < ($1.completedAt ?? .distantPast, $1.position)
        }
        // A "set" of ten minutes is a watch on which the set button was not pressed.
        let timed = traces.flatMap { trace in
            trace.sets.filter { $0.seconds >= 3 && $0.seconds <= 600 }.map {
                Timed(start: trace.start.addingTimeInterval($0.start), end: trace.start.addingTimeInterval($0.end), set: $0)
            }
        }.sorted { $0.start < $1.start }
        var out: [String: Timing] = [:]
        func heart(_ from: Date, _ to: Date) -> (average: Double, peak: Double, seconds: Int)? {
            traces.lazy.compactMap { $0.summary(from: from, to: to) }.first
        }
        func use(_ t: Timed, for set: WorkoutSet) {
            let during = heart(t.start, t.end)
            out[set.id] = Timing(average: during?.average, peak: during?.peak, seconds: t.set.seconds, rest: t.set.rest)
        }
        if let pairs = inOrder(done, timed) {
            for (set, t) in pairs { use(t, for: set) }
            return out
        }
        var used = Set<Int>(), byPair: [String: Int] = [:], previous: Date?
        for set in done {
            guard let mark = set.completedAt else { continue }
            defer { previous = mark }
            let near = timed.indices.filter {
                !used.contains($0) && mark.timeIntervalSince(timed[$0].end) <= late && timed[$0].end.timeIntervalSince(mark) <= early
            }.min { abs(timed[$0].end.timeIntervalSince(mark)) < abs(timed[$1].end.timeIntervalSince(mark)) }
            // The left and right of one round are often one set on the watch.
            if let i = near ?? set.pairID.flatMap({ byPair[$0] }) {
                used.insert(i)
                if let pair = set.pairID { byPair[pair] = i }
                use(timed[i], for: set)
                continue
            }
            // Sets ticked off together say nothing of when each was done.
            if let previous, mark.timeIntervalSince(previous) < 20 { continue }
            let from = max(mark.addingTimeInterval(-before), previous ?? .distantPast)
            guard let during = heart(from, mark), during.seconds >= 5 else { continue }
            out[set.id] = Timing(average: during.average, peak: heart(from, mark.addingTimeInterval(after))?.peak ?? during.peak)
        }
        return out
    }

    /// When the watch timed exactly as many sets as were logged, in an order that
    /// fits, each is the one at its place, however late they were ticked off.
    private static func inOrder(_ done: [WorkoutSet], _ timed: [Timed]) -> [(WorkoutSet, Timed)]? {
        guard done.count >= 2, done.count == timed.count else { return nil }
        let pairs = Array(zip(done, timed))
        let told = pairs.filter { $0.0.reps != nil && $0.1.set.reps != nil }
        let agree = told.filter { abs($0.0.reps! - Double($0.1.set.reps!)) <= 1 }.count
        guard told.count * 2 >= pairs.count, agree * 10 >= told.count * 8 else { return nil }
        guard pairs.allSatisfy({ set, t in set.completedAt.map { t.end.timeIntervalSince($0) <= early * 2 } ?? true }) else { return nil }
        return pairs
    }
}
