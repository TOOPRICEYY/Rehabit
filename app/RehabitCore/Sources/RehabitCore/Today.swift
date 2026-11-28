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
    public var id: String { injury.id }
}

/// A tissue's week with what makes it worth a line on the first screen.
public struct TissueWeekNote: Identifiable, Equatable, Sendable {
    public enum Reading: String, Sendable { case above, below }
    public let week: TissueWeek
    public let isInjured: Bool
    /// Above or below what this tissue's own weeks have been over the last
    /// year. Nil when it is neither, or there is too little history to tell.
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

    /// The routine to offer next: the one done longest ago; with none done
    /// yet, the first by name. Nil with no routine, or while a workout is in progress.
    public var suggestedSession: SessionSuggestion? {
        guard active == nil else { return nil }
        let used = routines.filter { $0.lastUsed != nil && !$0.items.isEmpty }
        if let oldest = used.min(by: { ($0.lastUsed ?? .distantPast, $0.name) < ($1.lastUsed ?? .distantPast, $1.name) }),
           let last = oldest.lastUsed {
            let day = Day(last, in: localZone)
            return SessionSuggestion(routine: oldest, reason: "Not done since \(day.readable)", lastDone: day)
        }
        guard let first = routines.filter({ !$0.items.isEmpty }).min(by: { $0.name.lowercased() < $1.name.lowercased() }) else { return nil }
        return SessionSuggestion(routine: first, reason: "Not done yet", lastDone: nil)
    }

    /// One injury's plan at a glance. Nil for an injury with no plan.
    public func planGlance(for injury: Injury) -> PlanGlance? {
        guard let plan = injury.plan, !plan.isEmpty else { return nil }
        let today = Day(clock, in: localZone)
        let all = milestones(for: injury)
        return PlanGlance(injury: injury, limits: ruleShort(for: injury), lastSession: ruleChecks(for: injury).first,
                          summary: ruleSummary(for: injury), nextMilestone: all.first { !$0.isReached },
                          milestonesReached: all.filter(\.isReached).count, milestones: all.count,
                          nextVisit: plan.nextVisit, daysToVisit: plan.nextVisit.map { $0.days(since: today) },
                          daysSinceOnset: max(0, today.days(since: injury.onset)))
    }

    /// For each tissue and side, the weekly ratios (this week against the mean
    /// of the four before) that only one in twenty of its own earlier weeks
    /// went below or above. Only tissues with enough history are in it.
    func ownWeekLimits() -> [String: (low: Double, high: Double)] {
        let settings = AppModel.weekLimits
        let today = Day(clock, in: localZone)
        let from = today.adding(-settings.historyDays - 35 - 28)
        let days = fullTissueDays(from: from, through: today)
        var series: [String: [Day: Double]] = [:]
        for d in days where d.dose > 0 { series[d.tissue + "|" + d.side.rawValue, default: [:]][d.day] = d.dose }
        var out: [String: (low: Double, high: Double)] = [:]
        // The ledger fills the 28 days before the first step reading at the
        // median. Those days are an estimate: a record that begins with them
        // begins, for this purpose, at the first reading.
        let firstSteps = firstStepReading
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
            }
            if hurt || reading != nil { out.append(TissueWeekNote(week: week, isInjured: hurt, reading: reading, ownLimit: limit)) }
        }
        return out.sorted { a, b in
            if a.isInjured != b.isInjured { return a.isInjured }
            return (a.week.tissue.region, a.week.tissue.name, a.week.side.rawValue) < (b.week.tissue.region, b.week.tissue.name, b.week.side.rawValue)
        }
    }

    /// Everything the first screen shows.
    public func today() -> TodaySummary {
        let day = Day(clock, in: localZone)
        return TodaySummary(
            day: day, workoutInProgress: active != nil,
            doneToday: workouts.filter { $0.startDay == day }.sorted { $0.start < $1.start },
            suggestion: suggestedSession, due: checkInRound, nextRound: reminderRounds.first,
            plans: injuries.filter(\.isActive).compactMap(planGlance),
            tissues: notableTissueWeeks(), recovery: recoveryReadings().filter(\.isOutsideUsual),
            overlaps: sessionOverlaps.count + activityOverlaps.count, unreadable: unreadableCount)
    }
}
