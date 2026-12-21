import Foundation

/// A plain statement about a set, shown while logging. It says what is true of
/// the load ("12 percent above your heaviest in 28 days"), with its reason. It
/// does not say what to do: progression is the physical therapist's call.
public struct Advice: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case intensityJump = "intensity_jump"
        case firstTime = "first_time"
        case layoff = "layoff_no_step_back"
        case reEntry = "re_entry"
        case density
        case injuredTissue = "injured_tissue"
        case painClimb = "pain_climb"
    }
    public let kind: Kind
    public let detail: String
    /// How far: the fraction above the reference for a jump in load, the days
    /// for a layoff. 0 where the statement has no size.
    public let amount: Double

    public init(kind: Kind, detail: String, amount: Double = 0) {
        self.kind = kind; self.detail = detail; self.amount = amount
    }
}

public struct AdvisorThresholds: Sendable {
    /// Load against the 28-day heaviest, or the heaviest since a strain. One
    /// step up is no exception: 30 to 35 lb is the next dumbbell and 17 percent.
    public var intensityJump = 1.10
    public var layoffDays = 7           // gap after which the same load is worth a note
    public var reEntryDays = 21         // a tissue unloaded this long, then loaded
    public var minShare = 0.25          // tissues carrying less than this are ignored
    public var densityMinDose = 5.0     // effective reps that count as "loaded"
    public init() {}
}

/// What a load is compared with: the heaviest load on record of the exercise on
/// that side in the 28 days before, or, when a tissue it loads was strained in
/// that time, since the strain. A load the site took before it was hurt says
/// little about what it takes now, and the load of the day itself least of all.
public struct LoadReference: Equatable, Sendable {
    public let kg: Double?
    /// The last day `kg` was lifted.
    public let day: Day?
    /// `kg` is a watch's average, so the heaviest set that day was at least this.
    /// It can show that a load is not new, and is nothing to be a step from.
    public var isAverage = false
    /// The strain the comparison starts after, if there was one.
    public let strain: Injury?
    /// The last day the exercise was done on this side at all, measured or not.
    public let lastDone: Day?
    /// Nothing at all was recorded for a long stretch since `lastDone`, so it may
    /// have been done without a record.
    public var recordBroke = false
    /// Not done since the strain.
    public var isFirstSinceStrain: Bool {
        guard let strain, let lastDone else { return false }
        return lastDone <= strain.onset
    }
}

/// The same rules as the service's exercise and tissue flags, applied to one
/// set before it is saved.
public struct Advisor: Sendable {
    public let ledger: Ledger
    public var thresholds = AdvisorThresholds()

    public init(ledger: Ledger = Ledger()) { self.ledger = ledger }

    /// The latest injury, in the window before a day, of a tissue and side a set loads.
    func strain(before set: LedgerSet, among injuries: [Injury]) -> Injury? {
        let tissues = Set((ledger.library.pattern(set.pattern)?.links ?? []).filter { $0.share >= thresholds.minShare }.map(\.tissue))
        return injuries.filter { injury in
            let age = set.day.days(since: injury.onset)
            return age > 0 && age <= ledger.settings.referenceWindowDays && !tissues.isDisjoint(with: injury.tissues)
                && Advisor.overlap(injury.side, set.side)
        }.max { $0.onset < $1.onset }
    }

    /// Whether two sides share one: "both" shares each of them.
    static func overlap(_ a: Side, _ b: Side) -> Bool { a == b || a == .both || b == .both }

    /// What a set's load is compared with. Injuries since resolved count: the
    /// question is what was lifted since, not whether it still hurts.
    public func reference(for candidate: LedgerSet, history: [LedgerSet], injuries: [Injury] = []) -> LoadReference {
        let earlier = history.filter { $0.day < candidate.day && $0.nameKey == candidate.nameKey }
        let strain = strain(before: candidate, among: injuries)
        let from = candidate.day.adding(-ledger.settings.referenceWindowDays)
        // From the start of the window, or the day after the strain.
        let start = strain.map { max(from, $0.onset.adding(1)) } ?? from
        let loads = earlier.filter {
            ($0.side == candidate.side || ($0.side == .both && $0.perHand && candidate.perHand))
                && ($0.loadKg ?? 0) > 0 && $0.day >= start
        }
        // At one load a measured set says more than an average.
        let best = loads.max { ($0.loadKg ?? 0, $0.estimated ? 0 : 1, $0.day) < ($1.loadKg ?? 0, $1.estimated ? 0 : 1, $1.day) }
        let lastDone = earlier.filter { Advisor.overlap($0.side, candidate.side) }.map(\.day).max()
        return LoadReference(kg: best?.loadKg, day: best?.day, isAverage: best?.estimated ?? false, strain: strain, lastDone: lastDone,
                             recordBroke: lastDone.map { recordBroke(from: $0, to: candidate.day, history) } ?? false)
    }

    /// Whether nothing at all was recorded for longer than `recordGapDays` between two days.
    private func recordBroke(from: Day, to: Day, _ history: [LedgerSet]) -> Bool {
        let limit = ledger.settings.recordGapDays
        guard to.days(since: from) > limit else { return false }
        let days = Set(history.lazy.map(\.day).filter { $0 >= from && $0 < to }).sorted() + [to]
        return zip(days, days.dropFirst()).contains { $1.days(since: $0) > limit }
    }

    /// `earlierTodayKg` is the heaviest set of the same exercise and side done
    /// earlier in the same session: the third set is not a jump from last week
    /// when the second set already went up.
    public func advice(for candidate: LedgerSet, history: [LedgerSet], injuries: [Injury] = [],
                       earlierTodayKg: Double? = nil) -> [Advice] {
        var out: [Advice] = []
        let t = thresholds
        let library = ledger.library
        let earlier = history.filter { $0.day < candidate.day }
        let reference = reference(for: candidate, history: history, injuries: injuries)
        let window = ledger.settings.referenceWindowDays
        let gap = reference.lastDone.map { candidate.day.days(since: $0) }

        if let gap, gap > window {
            let said = reference.recordBroke ? "First time on record since \(reference.lastDone?.readable ?? "")" : "First time in \(gap) days"
            out.append(Advice(kind: .firstTime, detail: said, amount: Double(gap)))
        } else if let gap, reference.isFirstSinceStrain, let strain = reference.strain {
            out.append(Advice(kind: .firstTime, detail: "First time since \(strain.label) (\(strain.onset.readable))",
                              amount: Double(gap)))
        }
        if let load = candidate.loadKg, load > 0 {
            let today = earlierTodayKg.flatMap { $0 > 0 ? $0 : nil }
            let average = reference.isAverage && (reference.kg ?? 0) > (today ?? 0)
            if !average, let best = [reference.kg, today].compactMap({ $0 }).max(), load > best * t.intensityJump {
                let percent = Int(((load / best - 1) * 100).rounded())
                let against = best > (reference.kg ?? 0) ? "the heaviest before it today"
                    : reference.strain.map { "the heaviest since \($0.label) (\($0.onset.readable))" } ?? "the heaviest in the last 28 days"
                out.append(Advice(kind: .intensityJump, detail: "\(percent) percent above \(against)", amount: load / best - 1))
            }
            // A layoff short of a first time, at no less than the last load measured.
            // The gap runs from the last day it was done, with or without a load to read.
            let measured = earlier.filter { $0.referenceKey == candidate.referenceKey && !$0.estimated && ($0.loadKg ?? 0) > 0 }
            if let gap, gap >= t.layoffDays, !out.contains(where: { $0.kind == .firstTime }),
               let lastDay = measured.map(\.day).max(),
               load >= (measured.filter { $0.day == lastDay }.compactMap(\.loadKg).max() ?? 0) * 0.999 {
                out.append(Advice(kind: .layoff, detail: "First time in \(gap) days, at the same or a heavier load",
                                  amount: Double(gap)))
            }
        }

        let links = (library.pattern(candidate.pattern)?.links ?? []).filter { $0.share >= t.minShare }
        guard !links.isEmpty else { return out }

        // When each tissue and side last carried any load, from the whole history.
        struct Key: Hashable { let tissue: String; let side: Side }
        var lastLoaded: [Key: Day] = [:]
        for set in earlier where ledger.effectiveReps(set) > 0 {
            for link in library.pattern(set.pattern)?.links ?? [] {
                for side in set.side.bodySides {
                    let key = Key(tissue: link.tissue, side: side)
                    if let known = lastLoaded[key], known >= set.day { continue }
                    lastLoaded[key] = set.day
                }
            }
        }
        // Yesterday's dose only needs the sets inside one reference window.
        let yesterday = candidate.day.adding(-1)
        let windowStart = yesterday.adding(-ledger.settings.referenceWindowDays)
        var yesterdayDose: [Key: Double] = [:]
        for record in ledger.setDoses(earlier.filter { $0.day >= windowStart }) where record.set.day == yesterday {
            for link in library.pattern(record.set.pattern)?.links ?? [] {
                for side in record.set.side.bodySides {
                    yesterdayDose[Key(tissue: link.tissue, side: side), default: 0] += link.share * record.dose
                }
            }
        }

        for side in candidate.side.bodySides {
            for link in links {
                let key = Key(tissue: link.tissue, side: side)
                let name = library.tissue(link.tissue)?.name ?? link.tissue
                let where_ = "\(name) (\(side.rawValue))"
                if let last = lastLoaded[key] {
                    let gap = candidate.day.days(since: last)
                    if gap >= t.reEntryDays {
                        out.append(Advice(kind: .reEntry, detail: "\(where_) has had no load for \(gap) days"))
                    }
                }
                if link.role == "prime", (yesterdayDose[key] ?? 0) >= t.densityMinDose {
                    out.append(Advice(kind: .density, detail: "\(where_) was also loaded yesterday"))
                }
                for injury in injuries where injury.isActive && injury.tissues.contains(link.tissue)
                    && (injury.side == side || injury.side == .both) {
                    out.append(Advice(kind: .injuredTissue,
                                      detail: "Loads \(where_): \(injury.label). Record how the \(side.rawValue) side feels on each set."))
                }
            }
        }
        // One line per kind and wording is enough on a small screen.
        var seen = Set<String>()
        return out.filter { seen.insert($0.kind.rawValue + $0.detail).inserted }
    }
}
