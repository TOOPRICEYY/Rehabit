import RehabitCore
import SwiftUI

// Small helpers the core does not have yet. The limits' tokens, the rule
// summary and milestone numbers now come from the core (`ruleShort(for:)`,
// `RuleSummary`, `MilestoneProgress.current`/`.target`/`.fraction`); what is
// left here is marked TODO core.

enum CoreStandIn {
    /// One session's outcome over both limits: over if either is over, not known
    /// if either is not known, within only when every limit set was kept.
    // TODO core: replace with RuleCheck.outcome.
    static func outcome(_ check: RuleCheck) -> RuleOutcome {
        let parts = [check.duringOutcome, check.settleOutcome].compactMap { $0 }
        if parts.contains(.over) { return .over }
        if parts.contains(.unknown) || parts.isEmpty { return .unknown }
        return .within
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

    /// How the latest sessions sat against the limits, in one line. Nil with no limits set.
    // TODO core: PlanGlance has only the last session; this looks at the last three.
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
