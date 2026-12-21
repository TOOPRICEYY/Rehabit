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

/// The week of an injured tissue as one line, left and right together where
/// both are injured and read the same.
public struct TissueLine: Identifiable, Equatable, Sendable {
    public let weeks: [TissueWeek]
    /// "Calf and soleus (left): 1.9× a usual week."
    public let sentence: String
    public var id: String { weeks.map(\.id).joined(separator: ",") }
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
    /// The week of each injured tissue and side. No other tissue is singled out for
    /// its week: on a real record a week 1.5 times the usual one came on 39 to 50
    /// percent of days for a single muscle group, so it says nothing about the day.
    public let tissues: [TissueWeek]
    /// The same, in as few lines as it takes.
    public let tissueLines: [TissueLine]
    /// Recovery measures outside the person's own usual range.
    public let recovery: [RecoveryReading]
    /// Sessions recorded twice that wait for a look, and records this version cannot read.
    public let overlaps: Int
    public let unreadable: Int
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

    /// The week of every injured tissue and side that was loaded or usually is.
    public func injuredTissueWeeks() -> [TissueWeek] {
        let injured = injuredTissueSides
        return tissueWeeks().filter { injured[$0.tissue.id]?.contains($0.side) ?? false }
            .sorted { ($0.tissue.region, $0.tissue.name, $0.side.rawValue) < ($1.tissue.region, $1.tissue.name, $1.side.rawValue) }
    }

    /// Those weeks as sentences: how the week compares with a usual one, and nothing about what that means.
    public func tissueLines(_ weeks: [TissueWeek]) -> [TissueLine] {
        func said(_ week: TissueWeek) -> String {
            if let ratio = week.ratio {
                let rounded = (ratio * 10).rounded() / 10
                return "\(rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded))× a usual week"
            }
            if week.isNew { return "loaded this week after four weeks of none" }
            return week.usualWeek == nil ? "no usual week to compare with yet" : "no load this week or in the four before"
        }
        var byTissue: [String: [TissueWeek]] = [:], order: [String] = []
        for week in weeks {
            if byTissue[week.tissue.id] == nil { order.append(week.tissue.id) }
            byTissue[week.tissue.id, default: []].append(week)
        }
        return order.flatMap { id -> [TissueLine] in
            let pair = byTissue[id] ?? []
            let groups = Set(pair.map(said)).count == 1 ? [pair] : pair.map { [$0] }
            return groups.map { group in
                let sides = Set(group.map(\.side))
                let where_ = sides.isSuperset(of: [.left, .right]) ? "both sides" : group[0].side.rawValue
                return TissueLine(weeks: group, sentence: "\(group[0].tissue.name) (\(where_)): \(said(group[0])).")
            }
        }
    }

    /// Everything the first screen shows.
    public func today() -> TodaySummary {
        let day = Day(now(), in: zone)
        let injured = injuredTissueWeeks()
        return TodaySummary(
            day: day, workoutInProgress: active != nil,
            doneToday: workouts.filter { $0.startDay == day }.sorted { $0.start < $1.start },
            suggestion: suggestedSession, due: checkInRound, nextRound: reminderRounds.first,
            plans: injuries.filter(\.isActive).compactMap(planGlance),
            tissues: injured, tissueLines: tissueLines(injured), recovery: recoveryReadings().filter(\.isOutsideUsual),
            overlaps: mergeOffers.count + otherOverlaps.count + activityOverlaps.count, unreadable: unreadableCount)
    }
}
