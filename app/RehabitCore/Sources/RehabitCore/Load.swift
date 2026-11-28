import Foundation

/// One tissue and side over the last week, against its own previous four weeks.
public struct TissueWeek: Identifiable, Equatable, Sendable {
    public let tissue: Tissue
    public let side: Side
    /// Dose in the last 7 days, in effective reps.
    public let week: Double
    /// Mean weekly dose over the 28 days before that. Nil when there is not yet
    /// a week of history to work it out from: unknown, which is not the same as
    /// a usual week of nothing (0).
    public let usualWeek: Double?
    public var id: String { tissue.id + "|" + side.rawValue }
    /// Nil when there was no load in the earlier four weeks to compare with, or no history yet.
    public var ratio: Double? { usualWeek.flatMap { $0 > 0 ? week / $0 : nil } }
    /// Loaded this week after four known weeks of nothing.
    public var isNew: Bool { usualWeek == 0 && week > 0 }

    public init(tissue: Tissue, side: Side, week: Double, usualWeek: Double?) {
        self.tissue = tissue; self.side = side; self.week = week; self.usualWeek = usualWeek
    }
}

/// The 35 days of tissue load up to the end of a week, with the sets read to work them out.
typealias LoadWindow = (end: Day, sets: [LedgerSet], days: [TissueDay])

/// What `AppModel` works out from the stored records and keeps until they
/// change. Each entry names the state it was worked out for: `revision` goes up
/// when stored records are read back, `version` (the model's `loadVersion`)
/// also when a set is typed, and `today` moves at midnight.
final class LoadCache {
    struct State: Equatable { var version: Int, revision: Int, today: Day }
    /// Resting heart rate by day and the trusted maximum.
    var heart: (revision: Int, resting: [Day: Double], max: Double?)?
    /// Steps and recorded sessions as load. A set being typed does not change them.
    var outside: (revision: Int, sets: [LedgerSet])?
    var overlaps: (revision: Int, pairs: [ActivityOverlap])?
    var firstStep: (revision: Int, day: Day?)?
    /// Every set, step and session as load.
    var all: (version: Int, revision: Int, sets: [LedgerSet])?
    /// Windows and what is read from them, by how many weeks back they end.
    var state: State?
    var windows: [Int: LoadWindow] = [:]
    var usual: [Int: (week: [String: Double], usual: [String: Double?])] = [:]
    /// Each tissue's own weekly limits (Today.swift). They rest on weeks at
    /// least a fortnight old, so a set typed in the workout in progress does
    /// not change them. A set of a finished session added, changed or removed
    /// can: `pastEdits` counts those.
    var weekLimits: (revision: Int, pastEdits: Int, day: Day, limits: [String: (low: Double, high: Double)])?
    var pastEdits = 0
}

/// Sets, steps and recorded activities as tissue load.
extension AppModel {
    // MARK: What counts as load

    func ledgerHistory() -> [(id: String, set: LedgerSet)] {
        if let history { return history }
        var existing = Set(workouts.map(\.id))
        if let active { existing.insert(active.id) }
        // In the workout in progress, once any set has been marked done, the sets
        // only planned so far are not load yet. With nothing marked, all count.
        let ticked = activeSets.contains { $0.isDone }
        let built = allSets.filter { set in
            existing.contains(set.workoutID) && !(set.workoutID == active?.id && !set.isDone && (set.planned == true || ticked))
        }
            .map { (id: $0.id, set: ledger.ledgerSet($0, profile: profile(on: $0.workoutDay))) }
        history = built
        return built
    }

    /// Each day's resting heart rate (the lowest reading of the day) and the
    /// trusted maximum: the highest any session recorded, once enough have.
    var heartRates: (resting: [Day: Double], max: Double?) {
        if let held = loadCache.heart, held.revision == revision { return (held.resting, held.max) }
        var resting: [Day: Double] = [:]
        for m in dailyMetrics(MetricName.restingHeartRate) where m.value > 0 { resting[m.day] = min(resting[m.day] ?? .infinity, m.value) }
        let most = ledger.observedMaxHR(workouts.compactMap { ActivitySummary.heartRate($0.activity?.maxHeartRate) })
        loadCache.heart = (revision, resting, most)
        return (resting, most)
    }

    func ledgerActivity(_ workout: Workout) -> LedgerActivity? {
        guard let activity = workout.activity else { return nil }
        // A kind the person chose wins over the watch's type and name; "none" adds nothing.
        return LedgerActivity(day: workout.startDay, type: activity.type, name: workout.title,
                              minutes: workout.minutes, averageHR: ActivitySummary.heartRate(activity.averageHeartRate),
                              countsAs: activity.countsAs,
                              steps: activity.steps.flatMap { $0 <= ActivitySummary.mostSteps ? $0 : nil })
    }

    /// `ActivitySummary.countsAs` for a session the person says adds no load.
    public static let notCounted = "none"

    /// The kinds a session can be counted as, by name.
    public var activityKinds: [(id: String, name: String)] {
        // The library's names can carry a note in brackets ("Pickleball (beyond its steps)"); a menu shows the plain name.
        library.activityRates.keys.sorted().map { id -> (id: String, name: String) in
            let full = library.pattern(id)?.name ?? id
            let plain = full.components(separatedBy: " (").first?.trimmingCharacters(in: .whitespaces) ?? full
            return (id, plain.isEmpty ? full : plain)
        }
        .sorted { $0.name < $1.name }
    }

    /// Sets what a session counts as (a pattern id, `notCounted`, or nil for
    /// the watch's own type). With `sameName`, every session of the same
    /// watch type and name gets it too, such as all of Garmin's "Cardio".
    public func setActivityCountsAs(_ kind: String?, for workout: Workout, sameName: Bool) {
        guard let activity = workout.activity else { return }
        let targets = sameName
            ? workouts.filter { $0.activity?.type == activity.type && $0.title == workout.title }
            : workouts.filter { $0.id == workout.id }
        for var target in targets {
            target.activity?.countsAs = kind
            update(target)
        }
    }

    /// How many sessions share this one's watch type and name.
    public func sessionsLike(_ workout: Workout) -> Int {
        guard let type = workout.activity?.type else { return 0 }
        return workouts.filter { $0.activity?.type == type && $0.title == workout.title }.count
    }

    /// Sessions with no sets (a run, a ride) as load, once each: of two
    /// records of one session (`activityOverlaps`) only the better counts.
    func activityHistory() -> [LedgerSet] {
        let twice = Set(activityOverlaps.map(\.other.id)), heart = heartRates
        return ledger.activitySets(workouts.filter { !twice.contains($0.id) }.compactMap(ledgerActivity),
                                   restingHR: heart.resting, maxHR: heart.max)
    }

    /// The activity a session with no sets counts as, or nil when it adds no load.
    func countedPattern(_ workout: Workout) -> String? {
        guard let item = ledgerActivity(workout), let pattern = ledger.activityPattern(item),
              library.activityRates[pattern] != nil else { return nil }
        return pattern
    }

    /// What a run, ride or other session with no sets adds to load: the
    /// pattern it counts as, its effective reps, and the tissue with the
    /// largest share. Nil for a session with sets.
    public func activityLoad(for workout: Workout) -> (pattern: String?, effectiveReps: Double, tissue: Tissue?)? {
        guard let item = ledgerActivity(workout) else { return nil }
        // The lesser of two records of one session adds nothing while both are held.
        if activityOverlaps.contains(where: { $0.other.id == workout.id }) { return (ledger.activityPattern(item), 0, nil) }
        let heart = heartRates
        guard let set = ledger.activitySets([item], restingHR: heart.resting, maxHR: heart.max).first else {
            return (ledger.activityPattern(item), 0, nil)
        }
        let top = library.pattern(set.pattern)?.links.max { $0.share < $1.share }
        return (set.pattern, (set.reps ?? 0) * (top?.share ?? 1), top.flatMap { library.tissue($0.tissue) })
    }

    /// Daily steps from every source, the largest reading of each day (phone and
    /// watch count the same walking), as walking load.
    func walkingHistory() -> [LedgerSet] {
        var steps: [Day: Double] = [:]
        for m in dailyMetrics(MetricName.steps) where m.value > 0 { steps[m.day] = max(steps[m.day] ?? 0, m.value) }
        // The heart-rate weighting of each day's steps; the mean when two sources have one.
        var weights: [Day: [Double]] = [:]
        for m in dailyMetrics(MetricName.stepHRWeight) where m.value.isFinite && m.value > 0 { weights[m.day, default: []].append(m.value) }
        return ledger.walkingSets(steps: steps, weights: weights.mapValues { $0.reduce(0, +) / Double($0.count) })
    }

    // MARK: Tissue weeks


    /// Each loaded tissue and side: the last 7 days against its own previous four weeks.
    public func tissueWeeks() -> [TissueWeek] { tissueWeeks(weeksAgo: 0) }

    /// The day load weeks end on: today, or a later day a session was already logged on.
    var loadToday: Day {
        // After a flight west the clock can read a day earlier than a session
        // already logged (a set, or a game the watch recorded); that session
        // still counts as this week.
        var today = Day(now(), in: zone)
        let logged = [allSets.map(\.workoutDay).max(), workouts.filter { $0.activity != nil }.map(\.startDay).max()].compactMap { $0 }.max()
        if let logged, logged > today { today = logged }
        return today
    }

    /// Everything that loads a tissue, as the ledger reads it: sets, steps and
    /// recorded sessions. Steps and sessions are read from the store once for
    /// each state of it, not again for every set typed.
    func loadSets() -> [LedgerSet] {
        let version = loadVersion
        if let held = loadCache.all, held.version == version, held.revision == revision { return held.sets }
        if loadCache.outside?.revision != revision { loadCache.outside = (revision, walkingHistory() + activityHistory()) }
        let sets = ledgerHistory().map(\.set) + (loadCache.outside?.sets ?? [])
        loadCache.all = (version, revision, sets)
        return sets
    }

    /// The 35 days of tissue load up to the end of a week (0 is the week ending
    /// today, 1 the week before), with the sets read to work them out. Kept
    /// until a set, a stored record or the day changes: one screen asks for the
    /// same window once for every tissue it draws.
    func loadWindow(weeksAgo: Int) -> LoadWindow {
        _ = tick
        let back = max(0, weeksAgo)
        let state = LoadCache.State(version: loadVersion, revision: revision, today: loadToday)
        if loadCache.state != state || loadCache.windows.count > 60 {
            loadCache.state = state; loadCache.windows = [:]; loadCache.usual = [:]
        }
        if let held = loadCache.windows[back] { return held }
        let end = state.today.adding(-7 * back)
        // 35 days are shown; the 28 before them are only needed as reference loads.
        let from = end.adding(-35 - ledger.settings.referenceWindowDays)
        let sets = loadSets().filter { $0.day >= from && $0.day <= end }
        let days = ledger.tissueDays(sets, through: end).filter { end.days(since: $0.day) < 35 && $0.day <= end }
        loadCache.windows[back] = (end, sets, days)
        return (end, sets, days)
    }

    /// Daily tissue load, walking included, for the `days` days ending today.
    func tissueDays(last days: Int) -> (end: Day, days: [TissueDay]) {
        _ = tick
        let end = loadToday
        return (end, fullTissueDays(from: end.adding(-days - ledger.settings.referenceWindowDays), through: end)
            .filter { end.days(since: $0.day) < days })
    }

    /// Daily tissue load, walking and activities included, over a long stretch.
    func fullTissueDays(from: Day, through end: Day) -> [TissueDay] {
        let sets = loadSets().filter { $0.day >= from && $0.day <= end }
        return ledger.tissueDays(sets, through: end).filter { $0.day <= end }
    }

    func cachedWeekLimits() -> [String: (low: Double, high: Double)] {
        let day = Day(now(), in: zone)
        if let held = loadCache.weekLimits, held.revision == revision, held.pastEdits == loadCache.pastEdits, held.day == day {
            return held.limits
        }
        let limits = ownWeekLimits()
        loadCache.weekLimits = (revision, loadCache.pastEdits, day, limits)
        return limits
    }

    /// The first day anything was logged or counted: a set, or steps.
    var firstRecordedDay: Day? {
        [firstTrainingDay, firstStepDay].compactMap { $0 }.min()
    }

    /// The first day with a set or a recorded activity.
    var firstTrainingDay: Day? {
        [allSets.map(\.workoutDay).min(), workouts.filter { $0.activity != nil }.map(\.startDay).min()].compactMap { $0 }.min()
    }

    /// The first day with a step reading.
    var firstStepDay: Day? {
        if let held = loadCache.firstStep, held.revision == revision { return held.day }
        let day = dailyMetrics(MetricName.steps).filter { $0.value > 0 }.map(\.day).min()
        loadCache.firstStep = (revision, day)
        return day
    }

    /// How many of the 28 days before a week (ending `end`) have a record
    /// behind them, for training and for steps apart: the two often start
    /// months apart.
    func priorDays(before end: Day) -> (training: Int, walking: Int) {
        func days(_ first: Day?) -> Int { first.map { min(28, max(0, end.adding(-7).days(since: $0) + 1)) } ?? 0 }
        return (days(firstTrainingDay), days(firstStepDay))
    }

    /// The usual week of each tissue and side in a window: the load of the 28
    /// days before its last 7 as a weekly rate. Training is spread over the
    /// days there is a training record for, so three weeks of history are not
    /// read as four with one of them empty. Walking is spread over all 28: the
    /// ledger fills the days before the first step reading at the median, so
    /// they are always there. A part with under a week of record behind it is
    /// unknown, and so is the usual week of a tissue that part loads.
    func usualWeeks(weeksAgo: Int) -> (week: [String: Double], usual: [String: Double?]) {
        let window = loadWindow(weeksAgo: weeksAgo), back = max(0, weeksAgo)
        if let held = loadCache.usual[back] { return held }
        var week: [String: Double] = [:], prior: [String: Double] = [:], walkWeek: [String: Double] = [:], walkPrior: [String: Double] = [:]
        for d in window.days where d.dose > 0 {
            let key = d.tissue + "|" + d.side.rawValue
            if window.end.days(since: d.day) < 7 { week[key, default: 0] += d.dose } else { prior[key, default: 0] += d.dose }
        }
        let walking = window.sets.filter { $0.pattern == Ledger.walkingPattern }
        for d in ledger.tissueDays(walking, through: window.end) where d.dose > 0 && d.day <= window.end && window.end.days(since: d.day) < 35 {
            let key = d.tissue + "|" + d.side.rawValue
            if window.end.days(since: d.day) < 7 { walkWeek[key, default: 0] += d.dose } else { walkPrior[key, default: 0] += d.dose }
        }
        let days = priorDays(before: window.end)
        var usual: [String: Double?] = [:]
        for key in Set(week.keys).union(prior.keys) {
            let trainedWeek = max(0, (week[key] ?? 0) - (walkWeek[key] ?? 0)), trainedPrior = max(0, (prior[key] ?? 0) - (walkPrior[key] ?? 0))
            var sum: Double? = 0
            if trainedWeek > 1e-9 || trainedPrior > 1e-9 {
                sum = days.training >= 7 ? trainedPrior * 7 / Double(days.training) : nil
            }
            if (walkWeek[key] ?? 0) > 0 || (walkPrior[key] ?? 0) > 0 {
                sum = days.walking >= 7 ? sum.map { $0 + (walkPrior[key] ?? 0) / 4 } : nil
            }
            usual[key] = sum
        }
        loadCache.usual[back] = (week, usual)
        return (week, usual)
    }

    /// Each loaded tissue and side for the week ending `weeksAgo` weeks before
    /// today, against its own four weeks before that.
    public func tissueWeeks(weeksAgo: Int) -> [TissueWeek] {
        let loads = usualWeeks(weeksAgo: weeksAgo)
        return loads.usual.compactMap { key, usual -> TissueWeek? in
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let tissue = library.tissue(parts[0]), let side = Side(rawValue: parts[1]) else { return nil }
            return TissueWeek(tissue: tissue, side: side, week: loads.week[key] ?? 0, usualWeek: usual)
        }.sorted { ($0.tissue.region, $0.tissue.name, $0.side.rawValue) < ($1.tissue.region, $1.tissue.name, $1.side.rawValue) }
    }

    /// One tissue and side in detail for the week ending `weeksAgo` weeks back:
    /// its dose in each of the five weeks up to then (oldest first) and the
    /// exercises that made up the last of them, largest first.
    public func tissueDetail(_ tissue: String, side: Side, weeksAgo: Int = 0) -> TissueDetail {
        let window = loadWindow(weeksAgo: weeksAgo)
        var weekly = [Double](repeating: 0, count: 5)
        for d in window.days where d.tissue == tissue && d.side == side {
            let back = window.end.days(since: d.day) / 7
            if (0..<5).contains(back) { weekly[4 - back] += d.dose }
        }
        var byExercise: [String: Double] = [:]
        for record in ledger.setDoses(window.sets)
        where window.end.days(since: record.set.day) < 7 && record.set.side.bodySides.contains(side) {
            for link in library.pattern(record.set.pattern)?.links ?? [] where link.tissue == tissue {
                byExercise[record.set.exercise, default: 0] += link.share * record.dose
            }
        }
        let contributions = byExercise.filter { $0.value > 0 }
            .map { TissueDetail.Contribution(exercise: $0.key, dose: $0.value) }
            .sorted { ($0.dose, $1.exercise) > ($1.dose, $0.exercise) }
        let usual = usualWeeks(weeksAgo: weeksAgo).usual[tissue + "|" + side.rawValue]
        return TissueDetail(tissue: tissue, side: side, weekEnding: window.end, weekly: weekly, contributions: contributions,
                            usualWeek: usual ?? (weekly.contains { $0 > 0 } ? nil : 0))
    }

    /// The sides of each tissue with an active injury.
    public var injuredTissueSides: [String: Set<Side>] {
        var out: [String: Set<Side>] = [:]
        for injury in injuries where injury.isActive {
            for tissue in injury.tissues { out[tissue, default: []].formUnion(injury.side.bodySides) }
        }
        return out
    }
}
