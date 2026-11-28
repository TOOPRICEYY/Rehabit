import RehabitCore
import SwiftUI

// Small stand-ins for what the core is getting in this redesign
// (`ruleShort(for:)`, a `RuleSummary` with within/over/unknown counts,
// `MilestoneProgress.current`/`.target`, a per-injury glance). Each is marked
// TODO core: delete it and call the core's version when that lands.

/// Sessions against the limits, counted by outcome.
// TODO core: replace with the core's RuleSummary (within / over / unknown counts).
struct RuleTally: Equatable {
    var within = 0, over = 0, unknown = 0
    var sessions: Int { within + over + unknown }
}

enum CoreStandIn {
    /// The limits as short tokens: "Pain ≤ 3 during", "Settled in 24 h".
    // TODO core: replace with AppModel.ruleShort(for:) / PainRule.tokens.
    static func ruleShort(for injury: Injury) -> [String] {
        guard let rule = injury.plan?.rule, !rule.isEmpty else { return [] }
        var out: [String] = []
        if let limit = rule.duringMax { out.append("Pain ≤ \(Format.number(limit)) during") }
        if let hours = rule.settleHours { out.append("Settled in \(Format.number(hours)) h") }
        return out
    }

    /// One session's outcome over both limits: over if either is over, not known
    /// if either is not known, within only when every limit set was kept.
    // TODO core: replace with RuleCheck.outcome.
    static func outcome(_ check: RuleCheck) -> RuleOutcome {
        let parts = [check.duringOutcome, check.settleOutcome].compactMap { $0 }
        if parts.contains(.over) { return .over }
        if parts.contains(.unknown) || parts.isEmpty { return .unknown }
        return .within
    }

    // TODO core: replace with AppModel.ruleSummary(for:) returning within/over/unknown.
    static func tally(_ checks: [RuleCheck]) -> RuleTally {
        var tally = RuleTally()
        for check in checks {
            switch outcome(check) {
            case .within: tally.within += 1
            case .over: tally.over += 1
            case .unknown: tally.unknown += 1
            }
        }
        return tally
    }

    /// One session against each limit, in a few words: "pain 2 ≤ 3", "settled 6 h", "settle ?".
    // TODO core: replace with RuleCheck.tokens.
    static func tokens(_ check: RuleCheck, rule: PainRule?) -> [(text: String, outcome: RuleOutcome)] {
        var out: [(String, RuleOutcome)] = []
        if let outcome = check.duringOutcome {
            let limit = rule?.duringMax.map { Format.number($0) } ?? "?"
            switch outcome {
            case .within: out.append(("pain \(Format.number(check.during)) ≤ \(limit)", .within))
            case .over: out.append(("pain \(Format.number(check.during)) > \(limit)", .over))
            case .unknown: out.append(("pain ?", .unknown))
            }
        }
        if let outcome = check.settleOutcome {
            let limit = rule?.settleHours.map { Format.number($0) } ?? "?"
            switch outcome {
            case .within: out.append(("settled \(Format.number(check.hoursToSettle.map { $0.rounded() } ?? 0)) h", .within))
            case .over: out.append(("not settled by \(limit) h", .over))
            case .unknown: out.append(("settle ?", .unknown))
            }
        }
        return out
    }

    /// Where an exercise milestone stands, as numbers for a progress bar: the
    /// closest set's load against the target load (or its reps or seconds when
    /// the milestone sets no load). Nil for a milestone ticked by hand.
    // TODO core: replace with MilestoneProgress.current / .target.
    static func numbers(_ progress: MilestoneProgress) -> (current: Double, target: Double, unit: String)? {
        let milestone = progress.milestone
        guard milestone.exercise != nil else { return nil }
        if let target = milestone.loadValue {
            let current = progress.set.flatMap { set in
                set.loadValue.map { $0 * set.loadUnit.kilograms / milestone.loadUnit.kilograms }
            } ?? 0
            return ((current * 10).rounded() / 10, target, milestone.loadUnit.rawValue)
        }
        if let target = milestone.count {
            let hold = progress.set?.kind == .hold
            return (progress.set?.count ?? 0, target, hold ? "s" : "reps")
        }
        return nil
    }

    /// How the latest sessions sat against the limits, in one line. Nil with no limits set.
    // TODO core: replace with PlanGlance's last outcome.
    static func limitStatus(_ checks: [RuleCheck], hasRule: Bool) -> (text: String, outcome: RuleOutcome)? {
        guard hasRule else { return nil }
        guard !checks.isEmpty else { return ("No sessions against the limits yet", .unknown) }
        let recent = Array(checks.prefix(3))
        if let over = recent.first(where: { outcome($0) == .over }) {
            return ("Over the limit on \(over.day.readable)", .over)
        }
        if recent.allSatisfy({ outcome($0) == .within }) {
            return (recent.count == 1 ? "Within limits last session" : "Within limits for the last \(recent.count) sessions", .within)
        }
        let known = recent.prefix { outcome($0) == .within }.count
        return (known > 0 ? "Within limits last session · earlier not known" : "Last session not known against the limits", .unknown)
    }
}

extension Injury {
    /// "Left side", "Both sides".
    var sideText: String { side == .both ? "Both sides" : "\(Format.side(side)) side" }

    /// Day 1 is the day it began.
    func dayNumber(today: Day = Day(Date())) -> Int { max(1, today.days(since: onset) + 1) }
}
