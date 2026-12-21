import Foundation

/// When to ask about pain after a session: as it ends, and the next morning.
/// Pain from loading a healing tissue often peaks hours later, so one reading at
/// the gym misses the part that says whether the load was tolerated; the next
/// morning, at the same hour every time, is the one that compares across sessions.
/// Questions that evening, 24 and 48 hours later were asked too, and on a real
/// record they mostly went unanswered and pushed the morning's off the list. The
/// daily question now carries the days after. Two are still asked where nothing
/// else would answer them: at the time a plan says pain should have settled, and
/// two days on when the daily question is off.
public struct PainSchedule: Sendable {
    public var morningHour = 8
    /// No question is asked from this local hour on.
    public var latestEveningHour = 22
    public var zone: TimeZone
    /// Whether every morning has a question of its own.
    public var daily: Bool

    public init(zone: TimeZone = .current, morningHour: Int = 8, daily: Bool = true) {
        self.zone = zone; self.morningHour = morningHour; self.daily = daily
    }

    /// Two questions about one injury closer together than this are one reading.
    public static let sameReading: TimeInterval = 4 * 3600
    /// Questions due within this long of each other are asked together.
    public static let roundSpan: TimeInterval = 90 * 60

    /// The moment of a day's morning question.
    public func morning(of day: Day) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = day.components
        return calendar.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: morningHour))
    }

    /// The injuries a workout loaded: active, and sharing a tissue and a side with any set.
    public func injuriesLoaded(by sets: [WorkoutSet], injuries: [Injury], library: Library = .standard,
                               minShare: Double = 0.25) -> [Injury] {
        injuries.filter { injury in
            injury.isActive && sets.contains { set in
                let sides = set.side.bodySides
                guard injury.side == .both || sides.contains(injury.side) else { return false }
                return (library.pattern(set.pattern)?.links ?? [])
                    .contains { $0.share >= minShare && injury.tissues.contains($0.tissue) }
            }
        }
    }

    /// A time moved out of the night: before the morning hour it becomes that
    /// morning, and from the latest evening hour on, an hour before it.
    func waking(_ time: Date, _ calendar: Calendar) -> Date {
        let hour = calendar.component(.hour, from: time)
        if hour < morningHour {
            return calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: time) ?? time
        }
        if hour >= latestEveningHour, latestEveningHour > morningHour {
            return calendar.date(bySettingHour: latestEveningHour - 1, minute: 0, second: 0, of: time) ?? time
        }
        return time
    }

    /// The checks to schedule for one injury when a workout ends.
    public func checks(for injury: Injury, workout: Workout, endedAt end: Date) -> [PainCheck] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func check(_ moment: PainCheckMoment, _ due: Date) -> PainCheck {
            PainCheck(injuryID: injury.id, workoutID: workout.id, moment: moment, dueAt: due, zone: zone,
                      updatedAt: end)
        }
        var out = [check(.afterSession, end)]
        // A session that ends after midnight but before the morning hour belongs
        // to the night before: "the next morning" is the morning now coming.
        let endsInSmallHours = calendar.component(.hour, from: end) < morningHour
        let morningDay = endsInSmallHours ? calendar.startOfDay(for: end)
            : calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))!
        // Two questions about one injury close together are one reading. The
        // earlier is kept: "right after" over a morning minutes later, and the
        // morning (the same hour after every session) over a later question.
        func add(_ moment: PainCheckMoment, _ due: Date) {
            if out.contains(where: { abs($0.dueAt.timeIntervalSince(due)) < PainSchedule.sameReading }) { return }
            out.append(check(moment, due))
        }
        if let morning = calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: morningDay) {
            add(.nextMorning, morning)
        }
        // The plan's own time to settle, where the next morning comes before it.
        if let limit = injury.plan?.rule?.settleHours, let morning = out.first(where: { $0.moment == .nextMorning }),
           end.addingTimeInterval(limit * 3600) > morning.dueAt {
            add(limit <= 36 ? .hours24 : .hours48, waking(end.addingTimeInterval(limit * 3600), calendar))
        }
        if !daily { add(.hours48, waking(end.addingTimeInterval(48 * 3600), calendar)) }
        return out
    }
}

/// How an injury's pain settled after one session: the readings in order, and
/// how long it took to come back to the reading before the session.
public struct SettlingSummary: Equatable, Sendable {
    public let peak: Double?
    /// Hours from the end of the session to the first reading from which pain
    /// stayed near baseline. Nil if it had not settled by the last answer.
    public let hoursToSettle: Double?
    public let answered: Int
    public let asked: Int

    /// `baseline` is the pain level the person had going in (a daily baseline or
    /// the previous settled value). Settled means back to within half a point of it.
    public init(checks: [PainCheck], baseline: Double, sessionEnd: Date) {
        let answeredChecks = checks.filter { $0.pain != nil }.sorted { $0.dueAt < $1.dueAt }
        asked = checks.filter { $0.moment != .flare }.count
        answered = answeredChecks.count
        peak = answeredChecks.compactMap(\.pain).max()
        // Settled at the first reading that is back near baseline with no later reading above it.
        // A reading taken as the session ends cannot show that: the reaction it would have to
        // rule out comes hours later. So with no later reading, settling stays unknown.
        var settledAt: Date?
        let delayed = answeredChecks.contains { $0.moment != .afterSession }
        for (i, check) in answeredChecks.enumerated() where delayed {
            let rest = answeredChecks[i...].compactMap(\.pain)
            if rest.allSatisfy({ $0 <= baseline + 0.5 }) {
                settledAt = check.answeredAt ?? check.dueAt
                break
            }
        }
        hoursToSettle = settledAt.map { max(0, $0.timeIntervalSince(sessionEnd) / 3600) }
    }
}
