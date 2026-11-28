import Foundation

/// The session to do next, and why it is the one offered.
public struct SessionSuggestion: Equatable, Sendable {
    public let routine: Routine
    /// "Not done since Nov 20, 2026" or "Not done yet".
    public let reason: String
    public let lastDone: Day?
}

/// One injury's plan at a glance: its limits, how the last session sat against
/// them, and the next thing to get back to. Describes; sets nothing.
public struct PlanGlance: Identifiable, Equatable, Sendable {
    public let injury: Injury
    /// The limits in a few words each: "Pain ≤ 3 during", "Settled in 24 h".
    public let limits: [String]
    /// The latest session that loaded the injury against each limit. Nil with
    /// no such limit or no such session in the last four weeks.
    public let lastSession: RuleCheck?
    /// Sessions of the last four weeks against the limits.
    public let summary: RuleSummary?
    /// The first milestone of the plan not reached yet.
    public let nextMilestone: MilestoneProgress?
    public let milestonesReached: Int
    public let milestones: Int
    public let nextVisit: Day?
    /// Days from today to the next visit; negative once it has passed.
    public let daysToVisit: Int?
    public let daysSinceOnset: Int
    /// The plan's rehab session, if one was chosen and still exists.
    public let routine: Routine?
    /// Times that session was done in the last 7 days, today included. Nil with no session chosen.
    public let sessionsThisWeek: Int?
    /// How often it is to be done, as the plan says. Nil when the plan does not say.
    public let frequencyPerWeek: Int?
    /// "2 of 3 in the last 7 days", or "2 in the last 7 days" with no number agreed. Nil with no session chosen.
    public var sessionsText: String? {
        guard let done = sessionsThisWeek else { return nil }
        return frequencyPerWeek.map { "\(done) of \($0) in the last 7 days" } ?? "\(done) in the last 7 days"
    }
    public var id: String { injury.id }
}

/// Tissue weeks that say the same thing, as one line: left and right
/// together, and neighbours in one region together.
public struct TissueLine: Identifiable, Equatable, Sendable {
    public let notes: [TissueWeekNote]
    public let isInjured: Bool
    public let reading: TissueWeekNote.Reading?
    /// "Calf and soleus, Achilles tendon (both sides): above their own usual range, 1.9× to 2× a usual week."
    public let sentence: String
    public var id: String { notes.map(\.id).joined(separator: ",") }
}

/// A tissue's week with what makes it worth a line on the first screen.
public struct TissueWeekNote: Identifiable, Equatable, Sendable {
    public enum Reading: String, Sendable { case above, below }
    public let week: TissueWeek
    public let isInjured: Bool
    /// Above or below what this tissue's own weeks have been over the last
    /// year. Nil when it is neither. With too few weeks for a range of its
    /// own, above only at twice its usual week, and then `ownLimit` is nil.
    public let reading: Reading?
    /// The ratio that only one in twenty of its own earlier weeks went beyond.
    public let ownLimit: Double?
    public var id: String { week.id }
}

/// Everything the first screen shows, worked out in one place.
public struct TodaySummary: Equatable, Sendable {
    public let day: Day
    public let workoutInProgress: Bool
    /// Finished sessions begun today, earliest first.
    public let doneToday: [Workout]
    /// Nil while a workout is in progress, or with no routine saved.
    public let suggestion: SessionSuggestion?
    public let due: [CheckInItem]
    public let nextRound: ReminderRound?
    /// Active injuries with a plan, most recent onset first.
    public let plans: [PlanGlance]
    /// Injured tissues first, then tissues whose week is outside their own usual range.
    public let tissues: [TissueWeekNote]
    /// The same, said in as few lines as it takes.
    public let tissueLines: [TissueLine]
    /// Recovery measures outside the person's own usual range.
    public let recovery: [RecoveryReading]
    /// Sessions recorded twice that wait for a look, and records this version cannot read.
    public let overlaps: Int
    public let unreadable: Int
}

/// The limits a tissue's week is judged against: its own earlier weeks.
public struct WeekLimitSettings: Sendable {
    public var percentile = 0.95        // beyond this share of its own earlier weeks
    public var historyDays = 365
    public var lagDays = 14             // the last fortnight is left out, so a bad stretch is not judged against itself
    public var minValues = 30           // earlier weeks needed before anything is said
    public var floor = 1.2              // and at least this far from the usual week, either way
    // A tissue with too few weeks for a range of its own is said to be above
    // only at twice its usual week (the top of the body map's scale), with at
    // least two loaded days' worth in the week.
    public var youngRatio = 2.0
    public var youngMinWeek = 10.0
    public init() {}
}

extension PainRule {
    /// The limits in a few words each, for a chip: "Pain ≤ 3 during", "Settled in 24 h".
    public var short: [String] {
        func plain(_ value: Double) -> String { value == value.rounded() ? String(Int(value)) : String((value * 10).rounded() / 10) }
        var out: [String] = []
        if let limit = duringMax { out.append("Pain ≤ \(plain(limit)) during") }
        if let hours = settleHours { out.append("Settled in \(plain(hours)) h") }
        return out
    }
}

extension RuleSummary {
    public var duringWithin: Int { duringKnown - duringOver }
    public var duringUnknown: Int { sessions - duringKnown }
    public var settleWithin: Int { settleKnown - settleOver }
    public var settleUnknown: Int { sessions - settleKnown }
}

extension AppModel {
    static let weekLimits = WeekLimitSettings()

    /// The limits of an injury's plan in a few words each. Empty with none set.
    public func ruleShort(for injury: Injury) -> [String] { injury.plan?.rule?.short ?? [] }

    /// The routine to offer next. First a plan's rehab session not yet done
    /// today: the one furthest behind what its plan says (with no number
    /// agreed, any not done today). Then the routine done longest ago, one
    /// never done counting as longest (the first by name among those). Nil
    /// with no routine left to offer, or while a workout is in progress.
    public var suggestedSession: SessionSuggestion? {
        guard active == nil else { return nil }
        let today = Day(now(), in: zone)
        func last(_ routine: Routine) -> Day? { routine.lastUsed.map { Day($0, in: zone) } }
        let behind = injuries.filter(\.isActive).compactMap { injury -> (glance: PlanGlance, routine: Routine, share: Double)? in
            guard let glance = planGlance(for: injury), let routine = glance.routine, let done = glance.sessionsThisWeek,
                  !sessions(of: routine, on: today) else { return nil }
            if let often = glance.frequencyPerWeek, done >= often { return nil }
            return (glance, routine, glance.frequencyPerWeek.map { Double(done) / Double($0) } ?? 0.5)
        }.min { ($0.share, $0.routine.lastUsed ?? .distantPast, $0.routine.name) < ($1.share, $1.routine.lastUsed ?? .distantPast, $1.routine.name) }
        if let behind {
            let count = behind.glance.sessionsText.map { ": \($0)" } ?? ""
            return SessionSuggestion(routine: behind.routine, reason: "Plan for \(behind.glance.injury.label)\(count)", lastDone: last(behind.routine))
        }
        // One never done is the one done longest ago. One already done today is not offered again today.
        let open = routines.filter { !$0.items.isEmpty && !sessions(of: $0, on: today) }
        guard let next = open.min(by: { ($0.lastUsed ?? .distantPast, $0.name.lowercased()) < ($1.lastUsed ?? .distantPast, $1.name.lowercased()) })
        else { return nil }
        let day = last(next)
        return SessionSuggestion(routine: next, reason: day.map { "Not done since \($0.readable)" } ?? "Not done yet", lastDone: day)
    }

    /// Whether a finished session begun from a routine was done on a day.
    private func sessions(of routine: Routine, on day: Day) -> Bool {
        workouts.contains { $0.startDay == day && isSession($0, of: routine) }
    }

    /// One injury's plan at a glance. Nil for an injury with no plan.
    public func planGlance(for injury: Injury) -> PlanGlance? {
        guard let plan = injury.plan, !plan.isEmpty else { return nil }
        let today = Day(now(), in: zone)
        let all = milestones(for: injury)
        let routine = plan.routineID.flatMap { id in routines.first { $0.id == id } }
        let done = routine.map { r in workouts.filter { (0..<7).contains(today.days(since: $0.startDay)) && isSession($0, of: r) }.count }
        return PlanGlance(injury: injury, limits: ruleShort(for: injury), lastSession: ruleChecks(for: injury).first,
                          summary: ruleSummary(for: injury), nextMilestone: all.first { !$0.isReached },
                          milestonesReached: all.filter(\.isReached).count, milestones: all.count,
                          nextVisit: plan.nextVisit, daysToVisit: plan.nextVisit.map { $0.days(since: today) },
                          daysSinceOnset: max(0, today.days(since: injury.onset)),
                          routine: routine, sessionsThisWeek: done, frequencyPerWeek: routine == nil ? nil : plan.frequencyPerWeek)
    }

    /// Sets the rehab session of an injury's plan and how often it is to be
    /// done. Nil for either clears it.
    public func setPlanRoutine(_ routine: Routine?, timesAWeek: Int?, for injury: Injury) {
        guard var current = injuries.first(where: { $0.id == injury.id }) else { return }
        var plan = current.plan ?? InjuryPlan()
        plan = InjuryPlan(rule: plan.rule, milestones: plan.milestones, setBy: plan.setBy, nextVisit: plan.nextVisit,
                          routineID: routine?.id, frequencyPerWeek: routine == nil ? nil : timesAWeek)
        guard plan != current.plan else { return }
        current.plan = plan.isEmpty ? nil : plan
        save(current)
    }

    /// For each tissue and side, the weekly ratios (this week against the mean
    /// of the four before) that only one in twenty of its own earlier weeks
    /// went below or above. Only tissues with enough history are in it.
    func ownWeekLimits() -> [String: (low: Double, high: Double)] {
        let settings = AppModel.weekLimits
        let today = Day(now(), in: zone)
        let from = today.adding(-settings.historyDays - 35 - 28)
        let days = fullTissueDays(from: from, through: today)
        var series: [String: [Day: Double]] = [:]
        for d in days where d.dose > 0 { series[d.tissue + "|" + d.side.rawValue, default: [:]][d.day] = d.dose }
        var out: [String: (low: Double, high: Double)] = [:]
        // The ledger fills the 28 days before the first step reading at the
        // median. Those days are an estimate: a record that begins with them
        // begins, for this purpose, at the first reading.
        let firstSteps = firstStepDay
        for (key, byDay) in series {
            guard var first = byDay.keys.min() else { continue }
            if let firstSteps, first == firstSteps.adding(-28) { first = firstSteps }
            var ratios: [Double] = []
            // As the service's weekly spike: judged on days the tissue was loaded,
            // once five weeks of its record lie behind the day.
            for day in byDay.keys where day.days(since: first) >= 34 {
                let age = today.days(since: day)
                guard age >= settings.lagDays, age <= settings.historyDays else { continue }
                var week = 0.0, prior = 0.0, loaded = 0
                for back in 0..<35 {
                    guard let dose = byDay[day.adding(-back)] else { continue }
                    if back < 7 { week += dose } else { prior += dose; loaded += 1 }
                }
                if prior > 0, loaded >= 2 { ratios.append(week / (prior / 4)) }
            }
            guard ratios.count >= settings.minValues else { continue }
            ratios.sort()
            let high = ratios[min(ratios.count - 1, Int(settings.percentile * Double(ratios.count)))]
            let low = ratios[Int((1 - settings.percentile) * Double(ratios.count))]
            out[key] = (low, high)
        }
        return out
    }

    /// Tissue weeks worth a line: every injured tissue and side loaded or usually
    /// loaded, then any other whose week is outside what its own weeks have
    /// been (beyond 19 in 20 of them, and at least a fifth from usual).
    public func notableTissueWeeks() -> [TissueWeekNote] {
        let injured = injuredTissueSides
        let limits = cachedWeekLimits()
        let floor = AppModel.weekLimits.floor
        var out: [TissueWeekNote] = []
        for week in tissueWeeks() {
            let hurt = injured[week.tissue.id]?.contains(week.side) ?? false
            var reading: TissueWeekNote.Reading?, limit: Double?
            if let ratio = week.ratio, let own = limits[week.id] {
                if ratio > own.high, ratio > floor { reading = .above; limit = own.high }
                else if ratio < own.low, ratio < 1 / floor { reading = .below; limit = own.low }
            } else if let ratio = week.ratio, ratio >= AppModel.weekLimits.youngRatio, week.week >= AppModel.weekLimits.youngMinWeek {
                reading = .above           // no range of its own yet: `ownLimit` stays nil
            }
            if hurt || reading != nil { out.append(TissueWeekNote(week: week, isInjured: hurt, reading: reading, ownLimit: limit)) }
        }
        return out.sorted { a, b in
            if a.isInjured != b.isInjured { return a.isInjured }
            return (a.week.tissue.region, a.week.tissue.name, a.week.side.rawValue) < (b.week.tissue.region, b.week.tissue.name, b.week.side.rawValue)
        }
    }

    /// Notable tissue weeks in as few lines as say it. An injured tissue has
    /// a line of its own, left and right together when both are injured and
    /// read the same. The rest are grouped by what is said of them and by
    /// region: twelve tissues above their usual range after one long day are
    /// one event, not twenty-four lines.
    public func tissueLines(_ notes: [TissueWeekNote]) -> [TissueLine] {
        func times(_ value: Double) -> String {
            let rounded = (value * 10).rounded() / 10
            return (rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)) + "×"
        }
        func sides(_ notes: [TissueWeekNote]) -> String {
            let found = Set(notes.map(\.week.side))
            return found.contains(.left) && found.contains(.right) ? "both sides" : (found.first?.rawValue ?? "")
        }
        func names(_ notes: [TissueWeekNote]) -> String {
            var seen: [String] = []
            for note in notes where !seen.contains(note.week.tissue.name) { seen.append(note.week.tissue.name) }
            return seen.joined(separator: ", ")
        }
        func ratios(_ notes: [TissueWeekNote]) -> String? {
            let values = notes.compactMap(\.week.ratio)
            guard let low = values.min(), let high = values.max() else { return nil }
            return times(low) == times(high) ? "\(times(high)) a usual week" : "\(times(low)) to \(times(high)) a usual week"
        }
        func said(_ note: TissueWeekNote) -> String {
            let young = note.reading != nil && note.ownLimit == nil
            let range = young ? "" : note.reading.map { $0 == .above ? "above its own usual range, " : "below its own usual range, " } ?? ""
            if let ratio = note.week.ratio { return range + "\(times(ratio)) a usual week" + (young ? " (too few weeks yet for a range of its own)" : "") }
            if note.week.isNew { return "loaded this week after four weeks of none" }
            return note.week.usualWeek == nil ? "no usual week to compare with yet" : "no load this week or in the four before"
        }
        var lines: [TissueLine] = []
        // Injured: one line a tissue; both sides in it when they say the same.
        var injured: [String: [TissueWeekNote]] = [:], order: [String] = []
        for note in notes where note.isInjured {
            if injured[note.week.tissue.id] == nil { order.append(note.week.tissue.id) }
            injured[note.week.tissue.id, default: []].append(note)
        }
        for id in order {
            let pair = injured[id] ?? []
            let groups = Set(pair.map(said)).count == 1 ? [pair] : pair.map { [$0] }
            for group in groups {
                lines.append(TissueLine(notes: group, isInjured: true, reading: group[0].reading,
                                        sentence: "\(names(group)) (\(sides(group))): \(said(group[0]))."))
            }
        }
        // The rest: by reading, then region.
        struct Key: Hashable { let reading: TissueWeekNote.Reading; let region: String; let young: Bool }
        var groups: [Key: [TissueWeekNote]] = [:], keys: [Key] = []
        for note in notes where !note.isInjured {
            guard let reading = note.reading else { continue }
            let key = Key(reading: reading, region: note.week.tissue.region, young: note.ownLimit == nil)
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(note)
        }
        for key in keys {
            let group = groups[key] ?? []
            let many = Set(group.map(\.week.tissue.id)).count > 1 || Set(group.map(\.week.side)).count > 1
            let range = key.young ? "well above \(many ? "their" : "its") usual week (too few weeks yet for a range of \(many ? "their" : "its") own)"
                : "\(key.reading == .above ? "above" : "below") \(many ? "their" : "its") own usual range"
            let amount = ratios(group).map { ", \($0)" } ?? ""
            lines.append(TissueLine(notes: group, isInjured: false, reading: key.reading,
                                    sentence: "\(names(group)) (\(sides(group))): \(range)\(amount)."))
        }
        return lines
    }

    /// Everything the first screen shows.
    public func today() -> TodaySummary {
        let day = Day(now(), in: zone)
        let notable = notableTissueWeeks()
        return TodaySummary(
            day: day, workoutInProgress: active != nil,
            doneToday: workouts.filter { $0.startDay == day }.sorted { $0.start < $1.start },
            suggestion: suggestedSession, due: checkInRound, nextRound: reminderRounds.first,
            plans: injuries.filter(\.isActive).compactMap(planGlance),
            tissues: notable, tissueLines: tissueLines(notable), recovery: recoveryReadings().filter(\.isOutsideUsual),
            overlaps: sessionOverlaps.count + activityOverlaps.count, unreadable: unreadableCount)
    }
}
