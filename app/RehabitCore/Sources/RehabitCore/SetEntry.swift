import Foundation

/// How an exercise's sets are split between the sides of the body.
public enum SideMode: String, CaseIterable, Codable, Sendable {
    /// Both sides work together: a barbell squat, a push-up.
    case together
    /// Each side logged by itself, a left and a right set per round.
    case perSide
    case leftOnly
    case rightOnly

    public var sides: [Side] {
        switch self {
        case .together: return [.both]
        case .perSide: return [.left, .right]
        case .leftOnly: return [.left]
        case .rightOnly: return [.right]
        }
    }
}

/// One line of the workout screen: a set done with both sides, or a left set
/// and a right set done as a pair. Either half of a pair can be missing.
public struct SetRound: Identifiable, Equatable, Sendable {
    public var both: WorkoutSet?
    public var left: WorkoutSet?
    public var right: WorkoutSet?
    /// Counted from 0 within the exercise, warm-ups included.
    public var index = 0

    public init(both: WorkoutSet? = nil, left: WorkoutSet? = nil, right: WorkoutSet? = nil, index: Int = 0) {
        self.both = both; self.left = left; self.right = right; self.index = index
    }

    public var id: String { [both, left, right].compactMap { $0?.id }.joined(separator: "+") }
    public var members: [WorkoutSet] { [both, left, right].compactMap { $0 } }
    public var isPair: Bool { both == nil }
    public var isWarmup: Bool { members.contains { $0.isWarmup } }
    public func set(on side: Side) -> WorkoutSet? {
        switch side { case .left: return left; case .right: return right; case .both: return both }
    }
    var firstPosition: Int { members.map(\.position).min() ?? 0 }
}

/// Every set of one exercise in a workout, in rounds.
public struct ExerciseBlock: Identifiable, Equatable, Sendable {
    public let exercise: String
    public var sets: [WorkoutSet]
    public var id: String { exercise }

    public init(exercise: String, sets: [WorkoutSet]) { self.exercise = exercise; self.sets = sets }

    /// The mode the sets are in now. A mix of both-sides and one-side sets
    /// counts as per side, so every set keeps a line of its own.
    public var mode: SideMode {
        let sides = Set(sets.map(\.side))
        if sides == [.both] || sides.isEmpty { return .together }
        if sides == [.left] { return .leftOnly }
        if sides == [.right] { return .rightOnly }
        return .perSide
    }

    /// The first set's convention, unit and kind: the card shows them once.
    public var sample: WorkoutSet? { sets.min { $0.position < $1.position } }

    /// Sets with both sides are a round each. A left and a right set that share
    /// a pair id are one round. Sets without one (older records, imports) are
    /// paired in order: the n-th left with the n-th right.
    public var rounds: [SetRound] {
        let ordered = sets.sorted { $0.position < $1.position }
        var rounds = ordered.filter { $0.side == .both }.map { SetRound(both: $0) }
        let lefts = ordered.filter { $0.side == .left }, rights = ordered.filter { $0.side == .right }
        var used = Set<String>()
        var looseLefts: [WorkoutSet] = []
        for left in lefts {
            guard let pair = left.pairID else { looseLefts.append(left); continue }
            let right = rights.first { $0.pairID == pair && !used.contains($0.id) }
            if let right { used.insert(right.id) }
            rounds.append(SetRound(left: left, right: right))
        }
        let rest = rights.filter { !used.contains($0.id) }
        rounds += rest.filter { $0.pairID != nil }.map { SetRound(right: $0) }
        let looseRights = rest.filter { $0.pairID == nil }
        for i in 0..<max(looseLefts.count, looseRights.count) {
            rounds.append(SetRound(left: i < looseLefts.count ? looseLefts[i] : nil,
                                   right: i < looseRights.count ? looseRights[i] : nil))
        }
        rounds.sort { $0.firstPosition < $1.firstPosition }
        for i in rounds.indices { rounds[i].index = i }
        return rounds
    }

    /// Exercises in the order they were first added.
    public static func blocks(_ sets: [WorkoutSet]) -> [ExerciseBlock] {
        var out: [ExerciseBlock] = []
        for set in sets.sorted(by: { $0.position < $1.position }) {
            if let i = out.firstIndex(where: { $0.exercise == set.exercise }) {
                out[i].sets.append(set)
            } else {
                out.append(ExerciseBlock(exercise: set.exercise, sets: [set]))
            }
        }
        return out
    }
}

extension WorkoutSet {
    /// What was lifted and how, the part a left and right set share; not how it felt.
    public var prescription: [Double?] {
        // The tempo as one number, so two sides that differ only in tempo are not taken for the same.
        let phases = tempo.map { Tempo($0)?.phases.reduce(0) { $0 * 1000 + $1 } ?? -1 }
        return [loadValue, reps, holdSeconds, kind == .hold ? 1 : 0,
                Double(LoadConvention.allCases.firstIndex(of: convention) ?? 0), loadUnit == .kg ? 1 : 0, phases]
    }

    /// The reps or seconds and how they are done; not the weight.
    public var counts: [Double?] { [reps, holdSeconds, kind == .hold ? 1 : 0, prescription.last ?? nil] }

    public mutating func copyCounts(from other: WorkoutSet) {
        reps = other.reps; holdSeconds = other.holdSeconds; kind = other.kind; tempo = other.tempo
    }

    /// With `unit`, the load is turned into that unit (to the half kilogram or
    /// the pound) instead of bringing the other set's unit with it.
    public mutating func copyPrescription(from other: WorkoutSet, in unit: WeightUnit? = nil) {
        loadValue = other.loadValue; reps = other.reps; holdSeconds = other.holdSeconds
        kind = other.kind; convention = other.convention; loadUnit = other.loadUnit
        tempo = other.tempo
        if let unit, unit != other.loadUnit {
            loadValue = other.loadValue.map { AppModel.rounded($0 * other.loadUnit.kilograms / unit.kilograms, in: unit) }
            loadUnit = unit
        }
    }
}

extension AppModel {
    public var activeBlocks: [ExerciseBlock] { ExerciseBlock.blocks(activeSets) }

    public func block(_ exercise: String) -> ExerciseBlock {
        ExerciseBlock(exercise: exercise, sets: activeSets.filter { $0.exercise == exercise })
    }

    /// The sides of the body with an active injury in a tissue this exercise
    /// really loads. An injury on both sides counts for both.
    public func injuredSides(for exercise: CatalogueExercise) -> Set<Side> {
        // An exercise with no movement mapped could load anything: every injured side counts.
        let pattern = library.pattern(exercise.pattern)
        let loaded = Set((pattern?.links ?? []).filter { $0.share >= 0.25 }.map(\.tissue))
        var sides = Set<Side>()
        for injury in injuries where injury.isActive && (pattern == nil || !loaded.isDisjoint(with: injury.tissues)) {
            sides.formUnion(injury.side.bodySides)
        }
        return sides
    }

    public func injuredSides(of exercise: String) -> Set<Side> {
        guard let set = activeSets.first(where: { $0.exercise == exercise }) else { return [] }
        return injuredSides(for: catalogueEntry(for: set))
    }

    /// Left and right follow each other unless the exercise loads a tissue
    /// injured on one side only: then the two sides are expected to differ.
    public func defaultLinked(_ exercise: String) -> Bool { injuredSides(of: exercise).count != 1 }

    public func isLinked(_ exercise: String) -> Bool { linkOverrides[exercise] ?? defaultLinked(exercise) }

    public func setLinked(_ linked: Bool, for exercise: String) { linkOverrides[exercise] = linked }

    /// True when this exercise's linked sides share reps or seconds and not weight.
    public func linksCountsOnly(_ exercise: String) -> Bool { active?.linkCountsOnly?.contains(exercise) ?? false }

    /// Links the sides for reps or seconds only (and links them, if they were
    /// not), or goes back to linking the weight too.
    public func setLinkCountsOnly(_ on: Bool, for exercise: String) {
        changeActive { workout in
            var names = (workout.linkCountsOnly ?? []).filter { $0 != exercise }
            if on { names.append(exercise) }
            workout.linkCountsOnly = names.isEmpty ? nil : names
        }
        if on { setLinked(true, for: exercise) }
    }

    /// The mode a newly added exercise starts in.
    public func startingMode(for exercise: CatalogueExercise) -> SideMode {
        exercise.unilateral ? .perSide : .together
    }

    /// Adds an exercise in a mode, or one more round if it is already in the
    /// workout. An exercise done before comes with as many working rounds as
    /// its last session had, each starting from the same set of that session.
    /// The rounds after the first are a plan until touched or ticked: left
    /// alone, they are among the `unfinishedSets` the person is asked about at
    /// the end, and are not kept by someone who marks their sets done.
    @discardableResult
    public func addExercise(_ exercise: CatalogueExercise, mode: SideMode) -> [WorkoutSet] {
        let existing = block(exercise.name)
        if !existing.sets.isEmpty { return addRound(to: existing) }
        var added = addRound(exercise, sides: mode.sides)
        func working(_ side: Side) -> [WorkoutSet] {
            previousSets(exercise: exercise.name, side: side).filter { !$0.isWarmup && $0.tag != .drop }
        }
        let rounds = min(8, mode.sides.map { working($0).count }.max() ?? 0)
        guard rounds > 1 else { return added }
        for round in 1..<rounds {
            for set in addRound(exercise, sides: mode.sides) {
                guard var next = activeSets.first(where: { $0.id == set.id }) else { continue }
                let previous = working(next.side)
                if round < previous.count { next.copyPrescription(from: previous[round]) }
                update(next)
                next.planned = true
                update(next)
                added.append(next)
            }
        }
        return added
    }

    /// Adds one round: a set for each side given, each copying the last set
    /// on its own side, or last session's on that side.
    @discardableResult
    public func addRound(_ exercise: CatalogueExercise, sides: [Side]) -> [WorkoutSet] {
        var added = sides.compactMap { addSet(exercise, side: $0) }
        if added.count == 2 {
            // The two halves of a round belong together whatever is removed later.
            let pair = UUID().uuidString
            for i in added.indices { added[i].pairID = pair }
            // A right side with nothing to go on starts from the left, unless the
            // right is the injured side: the healthy side's load is no starting
            // point for it. A linked right side that has drifted follows the left.
            let empty = added[1].loadValue == nil && added[1].reps == nil && added[1].holdSeconds == nil
            let injured = injuredSides(for: exercise).contains(added[1].side)
            if isLinked(exercise.name), linksCountsOnly(exercise.name) {
                // Linked for reps only: the right keeps the weight it came with.
                added[1].copyCounts(from: added[0])
            } else if ((empty && !injured) || isLinked(exercise.name)) && added[1].prescription != added[0].prescription {
                added[1].copyPrescription(from: added[0])
            }
            for set in added { update(set) }
        }
        return added
    }

    /// Adds the next round of an exercise already in the workout, in its current mode.
    @discardableResult
    public func addRound(to block: ExerciseBlock) -> [WorkoutSet] {
        guard let last = block.sets.max(by: { $0.position < $1.position }) else { return [] }
        return addRound(catalogueEntry(for: last), sides: block.mode.sides)
    }

    /// Saves a change to one half of a pair. While the sides are linked, a
    /// change to either side's load or reps is copied to the other, unless the
    /// other is already done: what was done is not rewritten, and the two
    /// sides, now different, are unlinked.
    public func update(_ set: WorkoutSet, partner: WorkoutSet?) {
        let before = activeSets.first { $0.id == set.id }
        update(set)
        guard let before, set.prescription != before.prescription, let partner,
              var other = activeSets.first(where: { $0.id == partner.id }), isLinked(set.exercise) else { return }
        if linksCountsOnly(set.exercise) {
            // Only a change to the reps or seconds crosses over; each side's weight is its own.
            guard set.counts != before.counts, other.counts != set.counts else { return }
            if other.isDone { setLinked(false, for: set.exercise) } else { other.copyCounts(from: set); update(other) }
            return
        }
        guard other.prescription != set.prescription else { return }
        if other.isDone {
            setLinked(false, for: set.exercise)
        } else {
            other.copyPrescription(from: set)
            update(other)
        }
    }

    /// True when going back to "together" would throw away a side that
    /// differs from its partner, so the person should be asked first.
    public func mergeLosesData(_ exercise: String) -> Bool {
        block(exercise).rounds.contains { r in
            guard let l = r.left, let rt = r.right else { return false }
            return l.prescription != rt.prescription || l.pain != rt.pain || l.notes != rt.notes
                || l.painType != rt.painType || l.repsInReserve != rt.repsInReserve
        }
    }

    /// Moves every set of an exercise to another side mode.
    /// - Per side: each set done with both sides becomes the left set and gets
    ///   a right twin with the same numbers (no pain or notes); a lone side
    ///   gets a partner.
    /// - Together or one side: each round keeps the half on `keep` (or the one
    ///   it has) and the other half is removed.
    public func setSideMode(_ mode: SideMode, for exercise: String, keep: Side = .left) {
        let current = block(exercise)
        guard let sample = current.sample, current.mode != mode || mode == .perSide else { return }
        let entry = catalogueEntry(for: sample)
        for round in current.rounds {
            switch mode {
            case .together, .leftOnly, .rightOnly:
                let target: Side = mode == .together ? .both : (mode == .leftOnly ? .left : .right)
                let preferred = mode == .together ? keep : target
                guard var kept = round.both ?? round.set(on: preferred) ?? round.left ?? round.right else { continue }
                // A half with nothing in it gives way to the half that holds the work.
                if !((kept.count ?? 0) > 0), let worked = round.members.first(where: { ($0.count ?? 0) > 0 }) { kept = worked }
                for other in round.members where other.id != kept.id { removeSet(id: other.id) }
                kept.side = target
                // Done if either half was: the work was done, whichever half's numbers are kept.
                kept.completedAt = (kept.count ?? 0) > 0 ? round.members.compactMap(\.completedAt).max() : nil
                if mode == .together { kept.pairID = nil }
                update(kept)
            case .perSide:
                if var both = round.both {
                    both.side = .left
                    update(both)
                    addTwin(of: both, entry: entry, sameSet: true)
                } else if let lone = round.left ?? round.right, round.left == nil || round.right == nil {
                    addTwin(of: lone, entry: entry)
                }
            }
        }
    }

    /// Adds the other side's set for a one-sided set, copying what was lifted.
    /// With `sameSet` the twin is the other half of a set that was done with
    /// both sides (a split), so it is done if that set was; otherwise it is a
    /// set still to do.
    @discardableResult
    func addTwin(of set: WorkoutSet, entry: CatalogueExercise, sameSet: Bool = false, copying: Bool? = nil) -> WorkoutSet? {
        let other: Side = set.side == .left ? .right : .left
        // Unless the person asked for a copy, an injured side is not given the other side's numbers.
        let copying = copying ?? !(injuredSides(for: entry).contains(other) && !injuredSides(for: entry).contains(set.side))
        guard var twin = addSet(entry, side: other) else { return nil }
        var set = activeSets.first { $0.id == set.id } ?? set
        if set.pairID == nil {
            set.pairID = UUID().uuidString
            update(set)
        }
        // A set done with both sides is copied as it was. A new set for a side
        // with an active injury does not take the other side's numbers: it keeps
        // its own from last time, or stays empty, as `addRound` leaves it.
        let injured = !sameSet && copying == false
        if !injured {
            twin.copyPrescription(from: set)
        } else {
            twin.kind = set.kind; twin.convention = set.convention
            if twin.loadValue == nil { twin.loadUnit = set.loadUnit }
        }
        twin.isWarmup = set.isWarmup; twin.tag = set.tag
        twin.range = set.range
        twin.pairID = set.pairID
        twin.completedAt = sameSet ? set.completedAt : nil
        twin.pain = nil; twin.painType = nil; twin.repsInReserve = nil; twin.notes = ""
        update(twin)
        return twin
    }

    /// Makes the other half of a round match this set's numbers, adding it if missing.
    public func copyToOtherSide(_ set: WorkoutSet) {
        guard set.side != .both else { return }
        let round = block(set.exercise).rounds.first { $0.members.contains { $0.id == set.id } }
        let otherSide: Side = set.side == .left ? .right : .left
        if var other = round?.set(on: otherSide) {
            other.copyPrescription(from: set)
            other.isWarmup = set.isWarmup
            update(other)
        } else {
            addTwin(of: set, entry: catalogueEntry(for: set), copying: true)
        }
    }

    /// Fills in a missing half of a round.
    public func fillMissingSide(of round: SetRound) {
        guard round.isPair, let lone = round.left ?? round.right, round.left == nil || round.right == nil else { return }
        addTwin(of: lone, entry: catalogueEntry(for: lone))
    }

    /// Splits one set done with both sides into a left and a right set.
    public func split(_ set: WorkoutSet) {
        guard set.side == .both else { return }
        var left = set
        left.side = .left
        update(left)
        addTwin(of: left, entry: catalogueEntry(for: set), sameSet: true)
    }

    /// Adds a copy of a round at the end of the exercise, with no pain recorded.
    public func duplicate(_ round: SetRound) {
        let pair = round.members.count == 2 ? UUID().uuidString : nil
        for set in round.members {
            guard var copy = addSet(catalogueEntry(for: set), side: set.side) else { continue }
            copy.copyPrescription(from: set)
            copy.isWarmup = set.isWarmup; copy.tag = set.tag; copy.range = set.range
            copy.pairID = pair
            update(copy)
        }
    }

    public func remove(_ round: SetRound) {
        for set in round.members { removeSet(id: set.id) }
    }

    /// Changes something about every set of an exercise at once.
    public func updateAll(of exercise: String, _ change: (inout WorkoutSet) -> Void) {
        for set in block(exercise).sets {
            var changed = set
            change(&changed)
            update(changed)
        }
    }

    /// Moves an exercise one place up (-1) or down (+1) in the workout.
    public func moveExercise(_ exercise: String, by offset: Int) {
        guard let i = activeBlocks.firstIndex(where: { $0.exercise == exercise }),
              activeBlocks.indices.contains(i + offset) else { return }
        moveExercise(exercise, to: i + offset)
    }

    /// Moves an exercise to a place in the workout (0 is first), as a drag does.
    public func moveExercise(_ exercise: String, to index: Int) {
        var blocks = activeBlocks
        guard let from = blocks.firstIndex(where: { $0.exercise == exercise }) else { return }
        let moving = blocks.remove(at: from)
        blocks.insert(moving, at: min(max(0, index), blocks.count))
        var position = 0
        for block in blocks {
            for set in block.sets.sorted(by: { $0.position < $1.position }) {
                if set.position != position {
                    var moved = set
                    moved.position = position
                    update(moved)
                }
                position += 1
            }
        }
    }

    /// Gives an exercise's sets another exercise's name and movement, keeping
    /// the numbers. If the new exercise is already in the workout the two merge.
    public func replaceExercise(_ exercise: String, with replacement: CatalogueExercise) {
        if holdRun.map({ $0.exercise == exercise }) ?? false { holdRun = nil }
        guard exercise != replacement.name else { return }
        if let link = linkOverrides.removeValue(forKey: exercise) { linkOverrides[replacement.name] = link }
        // The replacement takes the exercise's place in its superset.
        changeActive { workout in
            let groups = (workout.supersets ?? []).map { group -> [String] in
                var seen = Set<String>()
                return group.map { $0 == exercise ? replacement.name : $0 }.filter { seen.insert($0).inserted }
            }.filter { $0.count > 1 }
            workout.supersets = groups.isEmpty ? nil : groups
        }
        updateAll(of: exercise) { set in
            set.exercise = replacement.name
            set.pattern = replacement.pattern.isEmpty ? nil : replacement.pattern
            // The numbers are kept where they still mean the same thing. A load on
            // a bar is not a load on a push-up, and reps are not seconds of a plank.
            if set.convention != replacement.convention {
                if replacement.convention == .bodyweight { set.loadValue = nil }
                set.convention = replacement.convention
            }
            if set.kind != replacement.kind {
                set.kind = replacement.kind
                if replacement.kind == .hold { set.reps = nil } else { set.holdSeconds = nil }
            }
        }
    }

    public func removeExercise(_ exercise: String) {
        for set in block(exercise).sets { removeSet(id: set.id) }
        linkOverrides[exercise] = nil
        removeFromSuperset(exercise)
    }

    /// Last session's set on this side at this place in the order, if there was one.
    public func previousSet(exercise: String, side: Side, index: Int) -> WorkoutSet? {
        let previous = previousSets(exercise: exercise, side: side)
        return index < previous.count ? previous[index] : nil
    }

    /// When a set of the workout in progress was last marked done; before any
    /// is, when the workout began. A note or a changed number does not restart it.
    public var lastActivity: Date? { activeSets.compactMap(\.completedAt).max() ?? active?.start }

    /// Statements about any set of an exercise, each said once. A jump in
    /// load or a return after a layoff is said once per side, for the set it
    /// is most true of, and names that set: "Left, set 2: ...".
    public func advice(for block: ExerciseBlock) -> [Advice] {
        struct Named { let advice: Advice; let side: Side; let number: Int }
        var perSet: [String: Named] = [:], order: [String] = []
        var seen = Set<String>(), rest: [Advice] = []
        var number = 0
        for round in block.rounds where !round.isWarmup {
            number += 1
            for set in round.members {
                for item in advice(for: set) {
                    if item.kind == .intensityJump || item.kind == .layoff || item.kind == .firstTime {
                        let key = item.kind.rawValue + "|" + set.side.rawValue
                        if let held = perSet[key], held.advice.amount >= item.amount { continue }
                        if perSet[key] == nil { order.append(key) }
                        perSet[key] = Named(advice: item, side: set.side, number: number)
                    } else if seen.insert(item.detail).inserted {
                        rest.append(item)
                    }
                }
            }
        }
        let named = order.compactMap { perSet[$0] }.map { held -> Advice in
            let which = held.side == .both ? "Set \(held.number)"
                : "\(held.side == .left ? "Left" : "Right"), set \(held.number)"
            let text = held.advice.detail
            return Advice(kind: held.advice.kind, detail: "\(which): \(text.prefix(1).lowercased() + text.dropFirst())",
                          amount: held.advice.amount)
        }
        return named + painClimbs(in: block) + rest
    }

    /// Pain that has gone up over the working sets of an exercise today by a
    /// point or more, once per side: the lowest set so far and the latest. It
    /// says what was entered. Whether that ends the exercise is not the app's to say.
    func painClimbs(in block: ExerciseBlock) -> [Advice] {
        var bySide: [Side: [(number: Int, pain: Double)]] = [:], number = 0
        for round in block.rounds where !round.isWarmup {
            number += 1
            for set in round.members { if let pain = set.pain { bySide[set.side, default: []].append((number, pain)) } }
        }
        return [Side.left, .right, .both].compactMap { side in
            guard let read = bySide[side], let last = read.last,
                  let low = read.dropLast().min(by: { $0.pain < $1.pain }), last.pain - low.pain >= 1 else { return nil }
            func plain(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String(value) }
            let who = side == .both ? "Pain" : "\(side == .left ? "Left" : "Right"), pain"
            return Advice(kind: .painClimb, detail: "\(who) went from \(plain(low.pain)) on set \(low.number) to \(plain(last.pain)) on set \(last.number)",
                          amount: last.pain - low.pain)
        }
    }

    /// For each side of an exercise in the workout: what its load is compared
    /// with, and how far the heaviest working set entered so far is from it.
    /// Said while the weight is still being chosen, for every exercise and
    /// side, whatever the size of the step.
    public func loadSteps(for block: ExerciseBlock) -> [LoadStepLine] {
        let sets = block.rounds.filter { !$0.isWarmup }.flatMap(\.members)
        let sides = [Side.left, .right, .both].filter { side in sets.contains { $0.side == side } }
        let held = Dictionary(ledgerHistory().map { ($0.id, $0.set) }, uniquingKeysWith: { a, _ in a })
        let mine = Set(sets.map(\.id))
        let history = held.filter { !mine.contains($0.key) }.map(\.value)
        return sides.compactMap { side in
            let here = sets.filter { $0.side == side }
            let candidates = here.map { (set: $0, ledger: ledger.ledgerSet($0, profile: profile(on: $0.workoutDay))) }
            guard let top = candidates.max(by: { ($0.ledger.loadKg ?? 0) < ($1.ledger.loadKg ?? 0) }) else { return nil }
            let reference = advisor.reference(for: top.ledger, history: history, injuries: injuries)
            return LoadStepLine(side: side, reference: reference, topKg: top.ledger.loadKg.flatMap { $0 > 0 ? $0 : nil },
                                unit: top.set.loadUnit, convention: top.set.convention,
                                isStep: reference.isFirstSinceStrain
                                    || reference.lastDone.map { top.ledger.day.days(since: $0) > ledger.settings.referenceWindowDays } ?? false
                                    || (reference.isAverage ? false : reference.kg.map { (top.ledger.loadKg ?? 0) > $0 * advisor.thresholds.intensityJump } ?? false),
                                gapDays: reference.lastDone.map { top.ledger.day.days(since: $0) },
                                window: ledger.settings.referenceWindowDays)
        }
    }
}

/// One side of an exercise against the load it is compared with.
public struct LoadStepLine: Equatable, Sendable, Identifiable {
    public let side: Side
    public let reference: LoadReference
    /// The heaviest working set entered so far.
    public let topKg: Double?
    public let unit: WeightUnit
    public let convention: LoadConvention
    /// New ground: a first time in 28 days or since a strain, or more than 10 percent above the reference.
    public let isStep: Bool
    public let gapDays: Int?
    let window: Int
    public var id: String { side.rawValue }

    /// "Right. 28-day best 118 lb (Dec 4). Now 167 lb: 49 lb above it, 42%." Nil for an
    /// exercise with nothing to compare with and no gap to tell of (its first time ever).
    public var text: String? {
        func plain(_ kg: Double) -> String {
            let value = (kg / unit.kilograms * 10).rounded() / 10
            return "\(value == value.rounded() ? String(Int(value)) : String(value)) \(unit.rawValue)"
        }
        // With body weight in the load, the whole of it is what was compared.
        let whole = convention == .total || convention == .perHand ? "" : " with body weight"
        var parts: [String] = []
        if let best = reference.kg, let day = reference.day {
            let name = reference.strain.map { "Best since \($0.label) (\($0.onset.readable))" } ?? "\(window)-day best"
            parts.append("\(name): \(reference.isAverage ? "at least " : "")\(plain(best))\(whole), \(day.readable)\(reference.isAverage ? " (the watch gave an average)" : "")")
            if let top = topKg {
                let share = Int(((top / best - 1) * 100).rounded())
                if abs(top - best) < 0.05 { parts.append("The heaviest set here is the same") }
                else { parts.append("The heaviest set here is \(plain(abs(top - best))) \(top > best ? "above" : "below") it (\(abs(share))%)") }
            }
        } else if let gap = gapDays, gap > window {
            parts.append(reference.recordBroke ? "First time on record since \(reference.lastDone?.readable ?? "")" : "First time in \(gap) days")
        } else if reference.isFirstSinceStrain, let strain = reference.strain {
            parts.append("First time since \(strain.label) (\(strain.onset.readable))")
        } else if reference.lastDone != nil {
            parts.append("No weight on record in the last \(window) days to compare with")
        } else {
            return nil
        }
        let who = side == .both ? "" : (side == .left ? "Left. " : "Right. ")
        return who + parts.joined(separator: ". ") + "."
    }
}
