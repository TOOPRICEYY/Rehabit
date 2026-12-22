import Foundation
#if canImport(Observation)
import Observation
#endif

/// Everything the screens do, with no screen code in it, so it can be tested
/// without a phone. The views only read these properties and call these methods.
#if canImport(Observation)
@Observable
#endif
public final class AppModel {
    public private(set) var workouts: [Workout] = []        // finished, newest first
    /// Watch sessions merged into a workout logged here. Not in `workouts`, and
    /// their sets not in `allSets`: the logged workout stands for them.
    public private(set) var mergedSessions: [Workout] = []
    public private(set) var injuries: [Injury] = []
    public private(set) var checks: [PainCheck] = []
    /// Sessions to start from, the most recently used first.
    public private(set) var routines: [Routine] = []
    public private(set) var active: Workout?
    public private(set) var activeSets: [WorkoutSet] = []
    public internal(set) var lastError: String?
    /// Records in the database that this version cannot read. They are kept and exported.
    public private(set) var unreadableCount = 0
    /// Bumped when the now() should be read again; see `refreshClock()`.
    public private(set) var tick = 0
    /// Exercises in the workout in progress whose left and right sides were linked
    /// or unlinked by hand. The rest follow `defaultLinked(_:)`. Kept with the
    /// workout, so leaving the app mid-workout does not forget it.
    public var linkOverrides: [String: Bool] {
        get { active?.linkOverrides ?? [:] }
        set {
            guard var workout = active, (workout.linkOverrides ?? [:]) != newValue else { return }
            workout.linkOverrides = newValue.isEmpty ? nil : newValue
            workout.updatedAt = now()
            attempt { try store.save(workout) }
            active = workout
        }
    }
    /// When the rest countdown was last dismissed by hand. Not stored.
    public var restSkippedAt: Date?
    /// Seconds added to or taken from the rest running now. Not stored.
    public var restAdjust: RestAdjust?
    /// The hold being timed now, if one is. Not stored: it is a few seconds long.
    public internal(set) var holdRun: HoldRun?
    /// The set whose rest was dismissed, and the set most recently marked done. Not stored.
    var restSkippedFor: String?
    var lastMarkedDone: String?
    /// Goes up whenever stored records were saved and read back (a workout
    /// finished, a pain check answered, an injury saved, an import), so the
    /// app knows when to write its export for the Mac again.
    public internal(set) var revision = 0
    public var profile: Profile {
        didSet {
            guard profile != oldValue else { return }
            attempt { try store.setProfile(profile, at: now()) }
            history = nil; nameIndex = nil
        }
    }

    public let library: Library
    let store: Store
    let ledger: Ledger
    let advisor: Advisor
    /// The time now, to the millisecond, and the zone days are read in.
    let now: () -> Date
    let zone: TimeZone
    /// Every set held, of any workout.
    var allSets: [WorkoutSet] = []
    /// Goes up whenever what load is worked out from may have changed: a set,
    /// the profile, a body weight, a day's steps. The caches below are read
    /// against it, and a screen that reads one of them reads this too, so it
    /// is drawn again when the number moves.
    private(set) var loadVersion = 0
    /// Every set of a workout that still exists, in the form the ledger reads.
    /// Built when first needed and thrown away when a set or the profile changes.
    var history: [(id: String, set: LedgerSet)]? {
        didSet { if history == nil { loadVersion &+= 1 } }
    }
    /// Every set held, by exercise name as names are compared. Built when first
    /// needed and thrown away with `history`: lowercasing twelve thousand names
    /// on every keystroke is what made a long history slow.
    var nameIndex: [String: [WorkoutSet]]?
    /// Body weight by day, oldest first, one value a day. Built when first needed.
    var massSeries: [(day: Day, kg: Double)]?
    /// What is worked out from the stored records and kept until they change
    /// (Load.swift). A constant holding a class, so filling it while a screen
    /// is drawn is not itself a change the screens are told of: each entry is
    /// read through `revision` or `loadVersion`, which are.
    let loadCache = LoadCache()

    /// How long each kind of question stays on the list before it counts as missed.
    /// "Right after the session" answered the next day would be a different reading.
    /// A delayed question answered much later would be stored under a moment
    /// it does not describe, so it lapses after half a day and stays missing.
    static let afterSessionWindow: TimeInterval = 3 * 3600
    static let delayedWindow: TimeInterval = 12 * 3600
    static func window(_ moment: PainCheckMoment) -> TimeInterval {
        moment == .afterSession ? afterSessionWindow : delayedWindow
    }

    public init(store: Store, library: Library = .standard, zone: TimeZone = .current,
                now: @escaping () -> Date = Date.init) {
        // Times are kept to the millisecond, the precision they are stored and compared at.
        self.store = store; self.library = library; self.zone = zone
        self.now = { Stamp.date(Stamp.millis(now())) }
        ledger = Ledger(library: library)
        advisor = Advisor(ledger: ledger)
        profile = store.profile
        reload()
    }

    var schedule: PainSchedule { PainSchedule(zone: zone, morningHour: profile.morningHour, daily: profile.dailyCheckIn) }
    /// Changes the workout in progress (its supersets, the routine it came from) and saves it.
    func changeActive(_ change: (inout Workout) -> Void) {
        guard var workout = active else { return }
        let before = workout
        change(&workout)
        guard workout != before else { return }
        workout.updatedAt = now()
        attempt { try store.save(workout) }
        active = workout
    }

    /// Every set of an exercise, of any workout, under any of its names.
    func sets(named exercise: String) -> [WorkoutSet] {
        if nameIndex == nil {
            var index: [String: [WorkoutSet]] = [:]
            for (name, sets) in Dictionary(grouping: allSets, by: \.exercise) {
                index[AppModel.normal(name), default: []] += sets
            }
            nameIndex = index
        }
        return nameIndex?[AppModel.normal(exercise)] ?? []
    }

    func attempt(_ body: () throws -> Void) {
        do { try body(); lastError = nil } catch { lastError = String(describing: error) }
    }

    public func reload() {
        attempt {
            let everything = try store.all(Workout.self)
            active = everything.last { $0.end == nil }
            // One whose workout is gone from here stands by itself again.
            let here = Set(everything.filter { $0.mergedInto == nil }.map(\.id))
            mergedSessions = everything.filter { $0.mergedInto.map(here.contains) ?? false }
            let folded = Set(mergedSessions.map(\.id))
            workouts = everything.filter { $0.end != nil && !folded.contains($0.id) }.sorted { $0.start > $1.start }
            allSets = try store.all(WorkoutSet.self).filter { !folded.contains($0.workoutID) }
            activeSets = active.map { a in allSets.filter { $0.workoutID == a.id }.sorted { $0.position < $1.position } } ?? []
            injuries = try store.all(Injury.self).sorted { $0.onset > $1.onset }
            checks = try store.all(PainCheck.self).sorted { $0.dueAt < $1.dueAt }
            routines = try store.all(Routine.self).sorted {
                ($0.lastUsed ?? .distantPast, $1.name.lowercased()) > ($1.lastUsed ?? .distantPast, $0.name.lowercased())
            }
            unreadableCount = try store.unreadable().count
            history = nil; nameIndex = nil; massSeries = nil
        }
        revision += 1
    }

    /// Call when time has passed without any change to the data (the app came
    /// back to the front, or a minute went by), so lists that depend on the
    /// time of day are worked out again.
    public func refreshClock() { tick += 1 }

    // MARK: Workouts

    public func startWorkout(title: String = "Workout") {
        guard active == nil else { return }
        attempt {
            try store.save(Workout(title: title, start: now(), zone: zone))
        }
        reload()
    }

    public func renameActive(_ title: String) {
        guard var workout = active else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (name.isEmpty ? "Workout" : name) != workout.title else { return }
        workout.title = name.isEmpty ? "Workout" : name
        workout.updatedAt = now()
        attempt { try store.save(workout) }
        active = workout
    }

    /// The side a one-sided exercise most likely means: the side of the active
    /// injury whose tissue this exercise works hardest. Left if there is none.
    public func likelySide(for exercise: CatalogueExercise) -> Side {
        guard let pattern = library.pattern(exercise.pattern) else { return .left }
        return AppModel.hardestWorked(injuries.filter(\.isActive), by: pattern, minShare: 0.25)?.side ?? .left
    }

    /// Adds a set to the workout in progress. A repeat of an exercise on the
    /// same side copies the set before it (never its pain); a first set is
    /// prefilled from the last finished session. With no side given, a
    /// two-sided exercise is logged as both and a one-sided one on `likelySide`.
    ///
    /// With `workoutID` it adds to a finished workout instead, the same way:
    /// a set added afterwards to a workout already done (an imported one too).
    @discardableResult
    public func addSet(_ exercise: CatalogueExercise, side: Side? = nil, to workoutID: String? = nil) -> WorkoutSet? {
        let target = workoutID.map { id in workouts.first { $0.id == id } } ?? active
        guard let workout = target else { return nil }
        let isActive = workout.id == active?.id
        let current = isActive ? activeSets : sets(of: workout)
        let chosen = side ?? (exercise.unilateral ? likelySide(for: exercise) : .both)
        let position = (current.map(\.position).max() ?? -1) + 1
        var set: WorkoutSet
        let sameSide = current.filter { $0.exercise == exercise.name && $0.side == chosen }
        if let last = sameSide.last {
            set = last
            set.id = UUID().uuidString
            set.position = position
            set.pain = nil; set.painType = nil; set.repsInReserve = nil; set.notes = ""
            set.completedAt = nil; set.pairID = nil; set.tag = nil
            // The set after a warm-up or a drop set is a working set: it takes the
            // numbers of the working set before it, or of last session's, never the
            // warm-up's or the drop's lighter load.
            if last.isWarmup || last.tag == .drop {
                set.isWarmup = false
                let source = sameSide.last { !$0.isWarmup && $0.tag != .drop }
                    ?? prefillSets(for: exercise, side: chosen).first { !$0.isWarmup && $0.tag != .drop }
                if let source { set.copyPrescription(from: source) }
            }
            // Chosen here, never worked out by rule, whatever the set it copies was.
            set.sideInferred = workoutID == nil ? set.sideInferred.map { _ in false } : false
        } else {
            set = WorkoutSet(workout: workout, position: position, exercise: exercise.name,
                             pattern: exercise.pattern.isEmpty ? nil : exercise.pattern, side: chosen,
                             kind: exercise.kind, loadUnit: profile.unit, convention: exercise.convention)
            if !isActive { set.sideInferred = false }
            // Prefill from the first working set of last time, not a warm-up.
            let previous = prefillSets(for: exercise, side: chosen)
            if let first = previous.first(where: { !$0.isWarmup }) ?? previous.first {
                set.kind = first.kind; set.reps = first.reps; set.holdSeconds = first.holdSeconds
                set.loadValue = first.loadValue; set.loadUnit = first.loadUnit
                set.convention = first.convention
            }
        }
        set.updatedAt = now()
        attempt { try store.save(set) }
        allSets.append(set)
        if isActive { activeSets.append(set) }
        history = nil; nameIndex = nil
        return set
    }

    /// Saves a change to a set. A set that has been removed, or whose workout is
    /// gone, is not brought back by a late write from a field that still held it.
    public func update(_ set: WorkoutSet) {
        guard let index = allSets.firstIndex(where: { $0.id == set.id }),
              set.workoutID == active?.id || workouts.contains(where: { $0.id == set.workoutID }) else { return }
        var set = set
        if let pain = set.pain { set.pain = AppModel.cleanPain(pain) }
        // A set is done only with reps or seconds: clearing them takes the mark off.
        if set.completedAt != nil, !((set.count ?? 0) > 0) { set.completedAt = nil }
        // A side changed by hand is the person's, and is never worked out again by rule.
        if set.side != allSets[index].side { set.sideInferred = false }
        // Touched: no longer only a plan.
        let before = allSets[index]
        if set.planned == true, before.planned == true, set.prescription != before.prescription || set.pain != before.pain
            || set.notes != before.notes || set.completedAt != before.completedAt || set.isWarmup != before.isWarmup
            || set.tag != before.tag || set.repsInReserve != before.repsInReserve { set.planned = nil }
        guard set != allSets[index] else { return }
        set.updatedAt = now()
        attempt { try store.save(set) }
        // Patched in place: this runs on every keystroke, and reading the whole
        // database back each time is what made typing lag on a long history.
        let moved = allSets[index].position != set.position
        allSets[index] = set
        if let i = activeSets.firstIndex(where: { $0.id == set.id }) { activeSets[i] = set }
        if moved { activeSets.sort { $0.position < $1.position } }      // kept in the order shown
        history = nil; nameIndex = nil
    }

    public func removeSet(id: String) {
        attempt { try store.delete(WorkoutSet.self, id: id, at: now()) }
        allSets.removeAll { $0.id == id }
        activeSets.removeAll { $0.id == id }
        history = nil; nameIndex = nil
        if holdRun?.setID == id { holdRun = nil }
        if lastMarkedDone == id { lastMarkedDone = nil }
    }

    /// The sets of the most recent finished session of this exercise on this side.
    public func previousSets(exercise: String, side: Side) -> [WorkoutSet] {
        let finished = Dictionary(workouts.map { ($0.id, $0.start) }, uniquingKeysWith: { a, _ in a })
        let earlier = sets(named: exercise).filter { $0.side == side && finished[$0.workoutID] != nil }
        guard let last = earlier.max(by: { (finished[$0.workoutID] ?? .distantPast) < (finished[$1.workoutID] ?? .distantPast) }) else { return [] }
        return earlier.filter { $0.workoutID == last.workoutID }.sorted { $0.position < $1.position }
    }

    /// Names are compared the way the ledger compares them: "Dumbbell Bench Press" is "Bench Press (Dumbbell)".
    static func normal(_ name: String) -> String { ExerciseName.key(name) }

    /// The picker entry for a set already logged, so "add set" can repeat it.
    public func catalogueEntry(for set: WorkoutSet) -> CatalogueExercise {
        library.catalogue.first { $0.name == set.exercise }
            ?? CatalogueExercise(name: set.exercise, pattern: set.pattern ?? "", convention: set.convention,
                                 unilateral: set.side != .both)
    }

    /// The exercises a typed text finds, their own and the catalogue's: the
    /// closest match first, and among equal matches the one logged most. With
    /// nothing typed: their own, then the catalogue in its order.
    public func exerciseSearch(_ text: String) -> [CatalogueExercise] {
        let everything = customExercises + library.catalogue
        let query = Library.queryWords(text)
        guard !query.isEmpty else { return everything }
        return everything.enumerated().compactMap { index, entry -> (score: Int, used: Int, index: Int, entry: CatalogueExercise)? in
            guard let score = Library.match(query, name: entry.name) else { return nil }
            return (score, sets(named: entry.name).count, index, entry)
        }.sorted { ($0.score, $0.used, -$0.index) > ($1.score, $1.used, -$1.index) }.map(\.entry)
    }

    /// Exercises the person has added themselves, newest first, for the picker.
    public var customExercises: [CatalogueExercise] {
        let known = Set(library.catalogue.map { AppModel.normal($0.name) })
        var seen = Set<String>(), out: [CatalogueExercise] = []
        for set in allSets.reversed() {
            let key = AppModel.normal(set.exercise)
            if known.contains(key) || !seen.insert(key).inserted { continue }
            out.append(catalogueEntry(for: set))
        }
        return out
    }

    public func sets(of workout: Workout) -> [WorkoutSet] {
        allSets.filter { $0.workoutID == workout.id }.sorted { $0.position < $1.position }
    }

    /// Statements about this set against the history: load jump, layoff, a tissue
    /// coming back from weeks of nothing, an injured tissue being loaded.
    public func advice(for set: WorkoutSet) -> [Advice] {
        let others = ledgerHistory().filter { $0.id != set.id }.map(\.set)
        // The sets of this exercise and side already done in the same workout.
        let live = set.workoutID == active?.id
        let today = allSets.filter { $0.workoutID == set.workoutID && $0.id != set.id && $0.position < set.position
            && $0.side == set.side && AppModel.normal($0.exercise) == AppModel.normal(set.exercise) && !(live && isPending($0))
            && !$0.isEstimate }
            .compactMap { ledger.ledgerSet($0, profile: profile(on: $0.workoutDay)).loadKg }.max()
        return advisor.advice(for: ledger.ledgerSet(set, profile: profile(on: set.workoutDay)), history: others,
                              injuries: injuries, earlierTodayKg: today)
    }

    /// Ends the workout and schedules pain checks for each injury it loaded.
    /// Returns the checks that are due now (the after-session ones).
    @discardableResult
    public func finishWorkout(removingUnfinished: Bool = false) -> [PainCheck] {
        if removingUnfinished { for set in unfinishedSets { removeSet(id: set.id) } }
        // Rows added and never filled in were not done: they are not kept.
        for set in activeSets where set.isBlank { removeSet(id: set.id) }
        // Nor, for someone marking their sets, is a row laid out from a routine or
        // from last session and never touched or marked: it holds last time's
        // numbers, and keeping it would log work not done. With nothing marked at
        // all, the marks say nothing: the person was asked about those rows
        // (`unfinishedSets`), and the ones they chose to keep are kept.
        if activeSets.contains(where: \.isDone) {
            for set in activeSets where set.planned == true && !set.isDone { removeSet(id: set.id) }
        }
        pruneSupersets()
        for var set in activeSets where set.planned != nil { set.planned = nil; update(set) }
        guard var workout = active else { return [] }
        restSkippedAt = nil; restAdjust = nil; restSkippedFor = nil; lastMarkedDone = nil; holdRun = nil
        if activeSets.isEmpty {
            discardWorkout()
            return []
        }
        let end = now()
        workout.end = end
        workout.planned = nil
        workout.updatedAt = end
        // Never named: named for what was done, so a list of sessions is not a list of "Workout".
        if workout.title == "Workout" { workout.title = AppModel.title(for: activeSets) }
        // Begun by repeating a session or by hand, with the exercises of a routine: a session of that routine.
        if workout.routineID == nil { workout.routineID = routines.first { isSession(workout, of: $0) }?.id }
        let created = newChecks(for: workout, sets: activeSets, end: end)
        attempt {
            try store.save(workout)
            try store.saveAll(created)
            // A routine was done when a session of it is kept, not when it was
            // laid out: one started and left with nothing ticked was not done.
            if var used = routines.first(where: { $0.id == workout.routineID }) {
                used.lastUsed = end
                try store.save(used)
            }
        }
        reload()
        return created.filter { $0.moment == .afterSession }
    }

    /// A name for a session from its exercises, in the order done: "Squat,
    /// Bench Press +2". The equipment in brackets is left out.
    static func title(for sets: [WorkoutSet]) -> String {
        var names: [String] = []
        for set in sets.sorted(by: { $0.position < $1.position }) {
            let plain = set.exercise.components(separatedBy: " (").first?.trimmingCharacters(in: .whitespaces) ?? set.exercise
            if !plain.isEmpty, !names.contains(plain) { names.append(plain) }
        }
        guard !names.isEmpty else { return "Workout" }
        return names.prefix(2).joined(separator: ", ") + (names.count > 2 ? " +\(names.count - 2)" : "")
    }

    /// Saves a change to a finished workout: its title, notes, start or end.
    /// The start keeps its day as a fixed date, so moving it to another day
    /// moves the sets with it. An end before the start is taken as the start.
    public func update(_ workout: Workout) {
        guard let old = workouts.first(where: { $0.id == workout.id }) else { return }
        var workout = workout
        let name = workout.title.trimmingCharacters(in: .whitespacesAndNewlines)
        workout.title = name.isEmpty ? "Workout" : name
        if let end = workout.end, end < workout.start { workout.end = workout.start }
        if workout.end == nil { workout.end = old.end ?? workout.start }   // a finished workout stays finished
        // The day is the date it was logged on where it was logged. It moves only
        // with the start, and by as many days as the start moved: notes edited
        // after a flight, or a start put right by five minutes, must not move
        // the session to the date it was here.
        workout.startDay = old.startDay.adding(Day(workout.start, in: zone).days(since: Day(old.start, in: zone)))
        guard workout != old else { return }
        workout.updatedAt = now()
        attempt {
            try store.save(workout)
            if workout.startDay != old.startDay {
                var moved = sets(of: old)
                for i in moved.indices { moved[i].workoutDay = workout.startDay; moved[i].updatedAt = workout.updatedAt }
                try store.saveAll(moved)
            }
            if workout.end != old.end, let end = workout.end {
                // The questions still open were timed from the old end. They are
                // asked again from the new one; those whose time has passed are not.
                let open = checks.filter { $0.workoutID == workout.id && $0.isOpen }
                for check in open { try store.delete(PainCheck.self, id: check.id, at: now()) }
                checks.removeAll { check in open.contains { $0.id == check.id } }
                try store.saveAll(newChecks(for: workout, sets: sets(of: old), end: end))
            }
        }
        reload()
        reapplyImportedSides()   // a Hevy session moved to another day may fall in another injury's span
    }

    public func discardWorkout() {
        guard let workout = active else { return }
        deleteWorkout(workout)
    }

    /// Deletes a workout, its sets, and the pain questions that were still to
    /// be asked about it. Answers already given stay: the pain was real. A
    /// workout with anything logged in it can be restored for 30 days.
    public func deleteWorkout(_ workout: Workout) {
        // Sets laid out from a routine and never touched are last time's numbers, not something logged.
        // A recorded or hand-logged activity has no sets and is something logged all the same:
        // its tombstone stops the watch's copy coming back, so the trash is the only way back.
        let worthKeeping = workout.activity != nil
            || allSets.contains { $0.workoutID == workout.id && !$0.isBlank && $0.planned != true }
        if workout.id == active?.id { holdRun = nil; lastMarkedDone = nil; restAdjust = nil; restSkippedFor = nil }
        attempt {
            for part in mergedSessions where part.mergedInto == workout.id { try store.deleteWorkout(id: part.id, at: now(), keeping: true) }
            try store.deleteWorkout(id: workout.id, at: now(), keeping: worthKeeping)
            for check in checks where check.workoutID == workout.id && !check.isAnswered {
                try store.delete(PainCheck.self, id: check.id, at: now())
            }
        }
        reload()
    }

    /// Workouts deleted on this phone in the last 30 days, newest first.
    public var recentlyDeleted: [DeletedWorkout] {
        _ = revision; _ = tick
        let deleted = (try? store.deletedWorkouts(at: now())) ?? []
        let ids = Set(deleted.map(\.workout.id))
        // A merged watch session was deleted with its workout and comes back with it.
        return deleted.filter { !($0.workout.mergedInto.map(ids.contains) ?? false) }.map {
            DeletedWorkout(workout: $0.workout, sets: $0.sets.count, deletedAt: $0.deletedAt)
        }
    }

    /// Brings a deleted workout back with its sets. One that was thrown away
    /// in progress comes back finished. Its pain questions are not asked again.
    @discardableResult
    public func restoreWorkout(id: String) -> Bool {
        var restored = false
        attempt {
            let parts = try store.deletedWorkouts(at: now()).filter { $0.workout.mergedInto == id }.map(\.workout.id)
            restored = try store.restoreWorkout(id: id, at: now())
            if restored { for part in parts { _ = try store.restoreWorkout(id: part, at: now()) } }
        }
        reload()
        if restored { reapplyImportedSides() }
        return restored
    }

    // MARK: Injuries and pain

    public func save(_ injury: Injury) {
        var injury = injury
        injury.updatedAt = now()
        attempt {
            try store.save(injury)
            if !injury.isActive {
                // A resolved injury is not asked about any more. What was skipped
                // or left unanswered before then stays: it is part of its record.
                let time = now()
                for check in checks where check.injuryID == injury.id && check.isOpen
                    && check.dueAt.addingTimeInterval(AppModel.window(check.moment)) >= time {
                    try store.delete(PainCheck.self, id: check.id, at: time)
                }
            }
        }
        reload()
        // A log kept for the injured side reads differently once this injury is known.
        reapplyImportedSides()
    }

    /// Deletes an injury with all of its pain readings.
    public func deleteInjury(id: String) {
        attempt { try store.delete(Injury.self, id: id, at: now()) }
        reload()
        reapplyImportedSides()
    }

    /// Pain is 0 to 10 in half points. Anything else typed or dragged is pulled into that range.
    static func cleanPain(_ pain: Double) -> Double? {
        guard pain.isFinite else { return nil }
        let clamped = min(10, max(0, (pain * 2).rounded() / 2))
        return clamped == 0 ? 0 : clamped      // never the negative zero that -0.2 rounds to
    }

    public func answer(_ check: PainCheck, pain: Double, type: PainType? = nil, notes: String = "") {
        guard let clean = AppModel.cleanPain(pain) else {
            lastError = "That pain value is not a number."
            return
        }
        answer([(check: check, pain: clean, type: type, notes: notes)])
    }

    /// Records the injury's usual level now, outside any schedule. With a morning
    /// question about it open now, or due within a few hours, this is its answer:
    /// the two would be one reading, and the question is about the session.
    public func logBaseline(injury: Injury, pain: Double, type: PainType? = nil, notes: String = "") {
        guard AppModel.cleanPain(pain) != nil else {
            lastError = "That pain value is not a number."
            return
        }
        let time = now()
        let morning = checks.filter { check in
            check.injuryID == injury.id && check.isOpen && check.moment == .nextMorning
                && check.dueAt.timeIntervalSince(time) < PainSchedule.sameReading
                && time.timeIntervalSince(check.dueAt) <= AppModel.window(.nextMorning)
        }.max { $0.dueAt < $1.dueAt }
        if let morning { return answer(morning, pain: pain, type: type, notes: notes) }
        let check = PainCheck(injuryID: injury.id, workoutID: nil, moment: .baseline, dueAt: now(), zone: zone,
                              updatedAt: now())
        attempt { try store.save(check) }
        checks.append(check)
        answer(check, pain: pain, type: type, notes: notes)
    }

    public func painHistory(for injury: Injury) -> [PainCheck] {
        checks.filter { $0.injuryID == injury.id && $0.isAnswered }
    }
}

/// A workout deleted on this phone and still held, so it can be restored.
public struct DeletedWorkout: Identifiable, Equatable, Sendable {
    public let workout: Workout
    public let sets: Int
    public let deletedAt: Date
    public var id: String { workout.id }
}
