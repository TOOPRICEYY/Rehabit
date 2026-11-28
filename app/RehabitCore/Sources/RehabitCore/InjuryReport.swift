import Foundation

/// One day of an injury's story: what its tissues were asked to do and how it felt.
public struct InjuryDay: Identifiable, Equatable, Sendable {
    public let day: Day
    /// Effective reps on the injured side that day: the most loaded of the
    /// injury's tissues, walking included.
    public let load: Double
    /// The same for the other side. Nil for an injury on both sides.
    public let otherLoad: Double?
    /// True when a logged session loaded the injury that day (not walking alone).
    public let trained: Bool
    /// Lowest and highest answer to a question that day. Nil when none was answered.
    public let painLow: Double?
    public let painHigh: Double?
    /// The worst flare-up logged that day, if any.
    public let flare: Double?
    /// The highest pain recorded on a set that loaded the injury that day:
    /// pain under load, which is not the same measure as an answer to a question.
    public let setPain: Double?
    /// Weight moved on the injured side that day by sets that load the injury,
    /// in kilograms: load x reps (a hold counts 5 seconds as a rep). A load
    /// shared by both sides counts half for each. Unlike `load`, which is
    /// measured against each side's own usual weight, this compares the two
    /// sides in the same unit. Walking is not in it.
    public let volumeKg: Double
    /// The same for the other side. Nil for an injury on both sides.
    public let otherVolumeKg: Double?
    /// Sets that loaded the injury that day with no weight known for them (a
    /// body-weight movement with no share of body weight set for it, or no
    /// body weight in the profile). They are in `load` and not in `volumeKg`.
    public let unweighedSets: Int
    public var id: Day { day }
}

/// What one exercise did for an injury over a report's period.
public struct InjuryExerciseLine: Equatable, Sendable {
    public let exercise: String
    public let sessions: Int
    /// The first and the latest top set on the injured side in the period, as text ("20 lb x 12").
    public let first: String
    public let latest: String
    /// The latest top set on the other side, when it was logged too.
    public let other: String?
    public let maxPain: Double?
}

/// Sessions with no sets that loaded an injury over a report's period.
public struct InjuryActivityLine: Equatable, Sendable {
    /// What they count as: "Pickleball".
    public let activity: String
    public let sessions: Int
    public let minutes: Double
}

/// An injury's last weeks in numbers, for a physical therapist or a doctor.
public struct InjuryReport: Equatable, Sendable {
    public let injury: Injury
    public let start: Day
    public let end: Day
    public let days: [InjuryDay]
    /// Mean of the morning and daily answers in the period's last 7 days and
    /// in the 7 before them. Nil with no answers.
    public let recentPain: Double?
    public let earlierPain: Double?
    /// Questions whose time came in the period: answered with a number,
    /// skipped by choice, or left until they lapsed. One still open is in none.
    public let answered: Int
    public let skipped: Int
    public let missed: Int
    public var asked: Int { answered + skipped + missed }
    public let flares: [PainCheck]
    /// Effective reps per week on the injured side, oldest first, and on the other side.
    public let weeklyLoad: [Double]
    public let weeklyOtherLoad: [Double]?
    /// Weight moved per week on the injured side and on the other, in `unit`.
    public let weeklyVolume: [Double]
    public let weeklyOtherVolume: [Double]?
    public let unit: WeightUnit
    /// Sets in the period that loaded the injury with no weight known: in the load, not in weight moved.
    public let unweighedSets: Int
    public let exercises: [InjuryExerciseLine]
    /// Sessions with no sets (a game, a run, a ride) that loaded it, by what they count as.
    public var activities: [InjuryActivityLine] = []
    public let symmetry: [SymmetryRow]
    /// Sessions that loaded the injury and have a reading before and a delayed one after.
    public let sessionsFollowed: Int
    public let sessionsLoading: Int
    /// Of those followed: pain rose more than a point above the reading going in.
    public let sessionsRaisedPain: Int
    /// Of those that rose: back within half a point by the last reading.
    public let sessionsSettled: Int
    public let medianHoursToSettle: Double?
}

extension AppModel {
    /// Day by day for the `days` days ending today, oldest first.
    public func timeline(for injury: Injury, days: Int = 42) -> [InjuryDay] {
        let span = max(1, days)
        let window = tissueDays(last: span)
        let tissues = Set(injury.tissues)
        let injuredSides = injury.side.bodySides
        let otherSide: Side? = injury.side == .left ? .right : injury.side == .right ? .left : nil
        var load: [Day: Double] = [:], other: [Day: Double] = [:]
        for d in window.days where tissues.contains(d.tissue) {
            if injuredSides.contains(d.side) { load[d.day] = max(load[d.day] ?? 0, d.dose) }
            if d.side == otherSide { other[d.day] = max(other[d.day] ?? 0, d.dose) }
        }
        var trained = Set<Day>(), underLoad: [Day: Double] = [:]
        for workout in workouts where window.end.days(since: workout.startDay) < span {
            var loaded = injury
            loaded.resolvedOn = nil
            let sets = sets(of: workout)
            if !injuriesLoaded(by: workout, sets: sets, among: [loaded]).isEmpty {
                trained.insert(workout.startDay)
                if let pain = setPain(in: sets, for: injury) {
                    underLoad[workout.startDay] = max(underLoad[workout.startDay] ?? 0, pain)
                }
            }
        }
        var volume: [Day: Double] = [:], otherVolume: [Day: Double] = [:], unweighed: [Day: Int] = [:]
        let finished = Set(workouts.map(\.id)), first = window.end.adding(1 - span)
        let scale = Ledger(library: library)
        for set in allSets where finished.contains(set.workoutID) && set.workoutDay >= first && set.workoutDay <= window.end {
            guard library.pattern(set.pattern)?.links.contains(where: { $0.share >= 0.25 && tissues.contains($0.tissue) }) == true
            else { continue }
            let count = max(0, set.kind == .hold ? (set.holdSeconds ?? 0) / 5 : (set.reps ?? 0))
            guard let kg = scale.loadKg(set, profile: profile(on: set.workoutDay)), kg > 0, kg.isFinite else {
                // Work was done, but against a weight this record does not know.
                if count > 0, !set.side.bodySides.filter({ injuredSides.contains($0) || $0 == otherSide }).isEmpty {
                    unweighed[set.workoutDay, default: 0] += 1
                }
                continue
            }
            // One number for the whole bar or the whole body is shared by the two sides.
            let perSide = (set.side == .both && set.convention != .perHand ? kg / 2 : kg) * count
            for side in set.side.bodySides {
                if injuredSides.contains(side) { volume[set.workoutDay, default: 0] += perSide }
                if side == otherSide { otherVolume[set.workoutDay, default: 0] += perSide }
            }
        }
        var answers: [Day: [Double]] = [:], flares: [Day: Double] = [:]
        for check in checks where check.injuryID == injury.id {
            guard let pain = check.pain else { continue }
            let day = Day(check.answeredAt ?? check.dueAt, in: zone)
            if check.moment == .flare { flares[day] = max(flares[day] ?? 0, pain) } else { answers[day, default: []].append(pain) }
        }
        return (0..<span).map { back in
            let day = window.end.adding(back - span + 1)
            return InjuryDay(day: day, load: load[day] ?? 0, otherLoad: otherSide == nil ? nil : (other[day] ?? 0),
                             trained: trained.contains(day), painLow: answers[day]?.min(), painHigh: answers[day]?.max(),
                             flare: flares[day], setPain: underLoad[day], volumeKg: volume[day] ?? 0,
                             otherVolumeKg: otherSide == nil ? nil : (otherVolume[day] ?? 0),
                             unweighedSets: unweighed[day] ?? 0)
        }
    }

    /// A load as the person reads it: in the set's own unit, with what the number means.
    func describe(_ set: WorkoutSet) -> String {
        func number(_ value: Double) -> String {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        }
        var load: String
        switch set.convention {
        case .bodyweight: load = "body weight"
        case .bodyweightPlus: load = set.loadValue.map { "body weight + \(number($0)) \(set.loadUnit.rawValue)" } ?? "body weight"
        case .bodyweightMinus: load = set.loadValue.map { "body weight less \(number($0)) \(set.loadUnit.rawValue) of assistance" } ?? "body weight"
        case .perHand: load = set.loadValue.map { "\(number($0)) \(set.loadUnit.rawValue) each hand" } ?? "no load entered"
        case .total: load = set.loadValue.map { "\(number($0)) \(set.loadUnit.rawValue)" } ?? "no load entered"
        }
        if set.kind == .hold { return "\(load), held \(number(set.holdSeconds ?? 0)) s" }
        return "\(load) x \(number(set.reps ?? 0))"
    }

    /// The injury's last `days` days in numbers.
    public func report(for injury: Injury, days: Int = 28) -> InjuryReport {
        let span = max(7, days)
        let line = timeline(for: injury, days: span)
        let end = line.last?.day ?? Day(now(), in: zone), start = end.adding(1 - span)
        let inPeriod = { (day: Day) in day >= start && day <= end }
        let mine = checks.filter { $0.injuryID == injury.id && inPeriod(Day($0.answeredAt ?? $0.dueAt, in: zone)) }
        let questions = AppModel.standing(mine).filter { $0.dueAt <= now() }
        // "How is it" away from a session: the morning and daily answers.
        func resting(_ from: Day, _ to: Day) -> Double? {
            let values = questions.filter { $0.moment == .baseline || $0.moment == .nextMorning }
                .filter { check in
                    let day = Day(check.answeredAt ?? check.dueAt, in: zone)
                    return day >= from && day <= to
                }.compactMap(\.pain)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        // Whole weeks counted back from the last day. Days left over at the start
        // of a period that is not whole weeks are in `days` and in no week:
        // three days headed "week" beside seven would read as a fall.
        let whole = line.count / 7
        let recorded = firstRecordedDay
        let weeks = (0..<whole).map { index -> ArraySlice<InjuryDay> in
            let from = line.count - (whole - index) * 7
            return line[from..<(from + 7)]
        }.filter { week in
            // A week that ended before anything was recorded is not a week of no load; the latest always stands.
            guard let last = week.last?.day, last != line.last?.day else { return true }
            return recorded.map { last >= $0 } ?? false
        }
        // Exercises that load the injury, on the injured side.
        let tissues = Set(injury.tissues)
        let finished = Dictionary(workouts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var names: [String: String] = [:]
        for set in allSets where finished[set.workoutID] != nil && inPeriod(set.workoutDay)
            && !set.side.bodySides.filter({ injury.side.bodySides.contains($0) }).isEmpty {
            let loads = library.pattern(set.pattern)?.links.contains { $0.share >= 0.25 && tissues.contains($0.tissue) } ?? false
            if loads { names[AppModel.normal(set.exercise)] = set.exercise }
        }
        let exercises = names.values.sorted().compactMap { name -> InjuryExerciseLine? in
            let history = exerciseHistory(name).filter { inPeriod($0.day) }
            // The injured side's sessions; for an injury on both sides, every session.
            let own = history.filter { injury.side == .both || $0.side == injury.side || $0.side == .both }
            guard let first = own.first, let latest = own.last else { return nil }
            func top(_ session: ExerciseSession) -> String {
                (session.topSet ?? session.sets.max { ($0.holdSeconds ?? 0) < ($1.holdSeconds ?? 0) }).map(describe) ?? "no working set"
            }
            let otherSide = injury.side == .both ? nil : history.last { $0.side != injury.side && $0.side != .both }
            return InjuryExerciseLine(exercise: name, sessions: Set(own.map(\.workoutID)).count, first: top(first),
                                      latest: top(latest), other: otherSide.map(top),
                                      maxPain: own.compactMap(\.maxPain).max())
        }
        // How sessions were tolerated.
        var followed = 0, loading = 0, raised = 0, settled = 0, hours: [Double] = []
        for workout in workouts where inPeriod(workout.startDay) {
            guard let mine = settling(for: workout).first(where: { $0.injury.id == injury.id }) else { continue }
            loading += 1
            guard let baseline = mine.baseline, let summary = mine.summary,
                  mine.readings.contains(where: { $0.moment != .afterSession }) else { continue }
            followed += 1
            if (summary.peak ?? 0) > baseline + 1 {
                raised += 1
                if let h = summary.hoursToSettle { settled += 1; hours.append(h) }
            }
        }
        // Games, runs and rides that loaded it: they have no sets, so they are in no exercise line.
        var games: [String: (sessions: Int, minutes: Double)] = [:]
        var past = injury
        past.resolvedOn = nil
        for workout in workouts where inPeriod(workout.startDay) && workout.activity != nil {
            guard !injuriesLoaded(by: workout, sets: [], among: [past]).isEmpty, let pattern = countedPattern(workout) else { continue }
            let full = library.pattern(pattern)?.name ?? pattern
            let name = full.components(separatedBy: " (").first?.trimmingCharacters(in: .whitespaces) ?? full
            games[name, default: (0, 0)].sessions += 1
            games[name, default: (0, 0)].minutes += workout.minutes ?? 0
        }
        hours.sort()
        let median = hours.isEmpty ? nil : (hours.count % 2 == 1 ? hours[hours.count / 2]
                                            : (hours[hours.count / 2 - 1] + hours[hours.count / 2]) / 2)
        var report = InjuryReport(
            injury: injury, start: start, end: end, days: line,
            recentPain: resting(end.adding(-6), end), earlierPain: resting(end.adding(-13), end.adding(-7)),
            answered: questions.filter { $0.pain != nil }.count,
            skipped: questions.filter { $0.pain == nil && $0.skippedAt != nil }.count,
            missed: questions.filter { $0.isOpen && $0.dueAt.addingTimeInterval(AppModel.window($0.moment)) < now() }.count,
            flares: mine.filter { $0.moment == .flare }.sorted { $0.dueAt < $1.dueAt },
            weeklyLoad: weeks.map { $0.reduce(0) { $0 + $1.load } },
            weeklyOtherLoad: injury.side == .both ? nil : weeks.map { $0.reduce(0) { $0 + ($1.otherLoad ?? 0) } },
            weeklyVolume: weeks.map { $0.reduce(0) { $0 + $1.volumeKg } / profile.unit.kilograms },
            weeklyOtherVolume: injury.side == .both ? nil
                : weeks.map { $0.reduce(0) { $0 + ($1.otherVolumeKg ?? 0) } / profile.unit.kilograms },
            unit: profile.unit, unweighedSets: line.reduce(0) { $0 + $1.unweighedSets },
            exercises: exercises, symmetry: symmetry(for: injury, days: span),
            sessionsFollowed: followed, sessionsLoading: loading, sessionsRaisedPain: raised,
            sessionsSettled: settled, medianHoursToSettle: median)
        report.activities = games.map { InjuryActivityLine(activity: $0.key, sessions: $0.value.sessions, minutes: $0.value.minutes) }
            .sorted { ($0.sessions, $1.activity) > ($1.sessions, $0.activity) }
        return report
    }

    /// The report as plain Markdown, to share or print. It states what was
    /// logged, with the counts behind each number, and draws no conclusions.
    /// One document for several injuries: each injury's report in turn, under
    /// one title, with the closing line said once. Empty for no injuries.
    public func reportText(for injuries: [Injury], days: Int = 28) -> String {
        guard !injuries.isEmpty else { return "" }
        let closing = "Written by Rehabit from what was logged. It reports numbers and counts; it is not an assessment or advice."
        let parts = injuries.map { injury -> String in
            var lines = reportText(for: injury, days: days).components(separatedBy: "\n")
            if lines.last == closing { lines.removeLast() }
            while lines.last == "" { lines.removeLast() }
            // One level down: the injury's title sits under the document's.
            return lines.map { $0.hasPrefix("#") ? "#" + $0 : $0 }.joined(separator: "\n")
        }
        let end = Day(now(), in: zone)
        return (["# Injury report, \(end.readable)", ""] + [parts.joined(separator: "\n\n")] + ["", closing]).joined(separator: "\n")
    }

    public func reportText(for injury: Injury, days: Int = 28) -> String {
        let r = report(for: injury, days: days)
        func n(_ value: Double) -> String {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        }
        func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
        let side = injury.side == .both ? "both sides" : "\(injury.side.rawValue) side"
        let tissues = injury.tissues.compactMap { library.tissue($0)?.name }.joined(separator: ", ")
        var out: [String] = []
        // Text the person typed goes in as text: it cannot start a heading or a table row.
        func plain(_ text: String) -> String {
            text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                let trimmed = line.drop { $0 == " " || $0 == "\t" }
                let escaped = line.replacingOccurrences(of: "|", with: "\\|")
                return trimmed.hasPrefix("#") || trimmed.hasPrefix("|") || trimmed.hasPrefix("---") ? "\\" + escaped : escaped
            }.joined(separator: "\n")
        }
        let title = injury.label.split(whereSeparator: \.isNewline).joined(separator: " ")
        out.append("# \(title.isEmpty ? "Injury" : title)")
        out.append("")
        var facts = "\(side.prefix(1).uppercased() + side.dropFirst()); \(tissues.isEmpty ? "tissues not set" : tissues). "
        switch injury.onsetPrecision {
        case .day: facts += "Began on \(injury.onset.readable)"
        case .week: facts += "Began around \(injury.onset.readable)"
        case .month: facts += "Began in \(injury.onset.readableMonth)"
        }
        let since = max(0, r.end.days(since: injury.onset))
        let ago = since < 14 ? "\(since) day\(since == 1 ? "" : "s")" : "\(since / 7) weeks"
        facts += injury.resolvedOn.map { ", marked resolved \($0.readable)." } ?? ", \(ago) before this report."
        out.append(facts)
        if !injury.mechanism.isEmpty { out.append("How it happened: \(plain(injury.mechanism))") }
        out.append("Period: \(r.start.readable) to \(r.end.readable) (\(r.days.count) days).")
        out.append("")
        out.append("## Pain (0 to 10)")
        let underLoad = r.days.compactMap { day in day.setPain.map { (day.day, $0) } }
        if r.asked == 0 && r.flares.isEmpty {
            out.append("No pain questions were answered in this period.")
        } else {
            var counts = "- Questions answered: \(r.answered)."
            if r.skipped > 0 { counts += " Skipped: \(r.skipped)." }
            if r.missed > 0 { counts += " Not answered in time: \(r.missed)." }
            out.append(counts)
            switch (r.recentPain, r.earlierPain) {
            case let (recent?, earlier?):
                out.append("- Morning readings and daily checks, last 7 days: mean \(n(recent)). The 7 days before: mean \(n(earlier)).")
            case let (recent?, nil):
                out.append("- Morning readings and daily checks, last 7 days: mean \(n(recent)). None in the 7 days before.")
            default:
                out.append("- No morning reading or daily check in the last 7 days.")
            }
            let highs = r.days.compactMap { day in day.painHigh.map { (day.day, $0) } }
            if let worst = highs.max(by: { $0.1 < $1.1 }) { out.append("- Highest answer: \(n(worst.1)) on \(worst.0.readable).") }
            if r.flares.isEmpty {
                out.append("- Flare-ups logged: none.")
            } else {
                out.append("- Flare-ups logged: \(r.flares.count).")
                for flare in r.flares {
                    let about = [flare.context, flare.painType?.rawValue, flare.notes.isEmpty ? nil : flare.notes]
                        .compactMap { $0 }.joined(separator: "; ")
                    out.append("  - \(Day(flare.dueAt, in: zone).readable): \(n(flare.pain ?? 0))\(about.isEmpty ? "" : " (\(about))")")
                }
            }
        }
        if let worst = underLoad.max(by: { $0.1 < $1.1 }) {
            out.append("- Pain recorded during sets that load it: on \(underLoad.count) day\(underLoad.count == 1 ? "" : "s"), highest \(n(worst.1)) on \(worst.0.readable).")
        }
        out.append("")
        out.append("## Load on the injured tissue")
        out.append("Effective reps count each side against its own usual weight (a rep at the usual weight is 1, heavier counts more), so they show how each side's week compares with its own normal. Daily steps are included for leg tissues. Weight moved is load x reps in \(r.unit.rawValue) and compares the two sides directly; walking is not in it.")
        out.append("")
        func whole(_ value: Double) -> String { String(Int(value.rounded())) }
        if r.weeklyOtherLoad == nil {
            out.append("| Week ending | Effective reps | Weight moved (\(r.unit.rawValue)) |")
            out.append("|---|---|---|")
        } else {
            out.append("| Week ending | Injured side, effective reps | Other side | Injured side, weight moved (\(r.unit.rawValue)) | Other side |")
            out.append("|---|---|---|---|---|")
        }
        for (i, load) in r.weeklyLoad.enumerated() {
            let ending = r.end.adding(-7 * (r.weeklyLoad.count - 1 - i)).readable
            if let other = r.weeklyOtherLoad, let otherVolume = r.weeklyOtherVolume {
                out.append("| \(ending) | \(n(load)) | \(n(other[i])) | \(whole(r.weeklyVolume[i])) | \(whole(otherVolume[i])) |")
            } else {
                out.append("| \(ending) | \(n(load)) | \(whole(r.weeklyVolume[i])) |")
            }
        }
        if r.unweighedSets > 0 {
            out.append("")
            out.append("\(r.unweighedSets) set\(r.unweighedSets == 1 ? "" : "s") that loaded it had no weight known (body-weight movements): \(r.unweighedSets == 1 ? "it is" : "they are") in effective reps and not in weight moved.")
        }
        out.append("")
        out.append("## Exercises that load it")
        if r.exercises.isEmpty {
            out.append("None logged in this period.")
        } else {
            for line in r.exercises {
                var text = "- \(line.exercise): \(line.sessions) session\(line.sessions == 1 ? "" : "s"). "
                text += line.sessions == 1 ? "Top set \(line.latest)." : "Top set went from \(line.first) to \(line.latest)."
                if let other = line.other { text += " Other side, latest: \(other)." }
                if let pain = line.maxPain { text += " Highest pain during a set: \(n(pain))." }
                out.append(text)
            }
        }
        if !r.activities.isEmpty {
            out.append("")
            out.append("## Activities that load it")
            for line in r.activities {
                out.append("- \(line.activity): \(line.sessions) session\(line.sessions == 1 ? "" : "s"), \(n(line.minutes)) minutes in all.")
            }
        }
        let compared = r.symmetry.filter { $0.ratio != nil }
        if !compared.isEmpty {
            out.append("")
            out.append("## Injured side against the other")
            for row in compared {
                guard let ratio = row.ratio else { continue }
                let what = row.latest.measure == .e1RM ? "estimated one-rep max"
                    : row.latest.measure == .loadReps ? "load x reps of the best set"
                    : row.latest.measure == .holdLoad ? "load held x seconds" : "seconds held"
                var text = "- \(row.exercise): \(percent(ratio)) of the other side (\(what)) on \(row.latest.day.readable)"
                if let first = row.firstRatio { text += "; \(percent(first)) at the start of the period" }
                out.append(text + ".")
            }
        }
        out.append("")
        out.append("## After sessions")
        if r.sessionsLoading == 0 {
            out.append("No session loaded this injury in the period.")
        } else {
            out.append("- Sessions that loaded it: \(r.sessionsLoading). With a reading before and a later one after: \(r.sessionsFollowed).")
            if r.sessionsFollowed > 0 {
                out.append("- Pain rose more than 1 point above the reading before in \(r.sessionsRaisedPain) of \(r.sessionsFollowed).")
                if r.sessionsRaisedPain > 0 {
                    var text = "- Of those, back within half a point by the last reading: \(r.sessionsSettled)"
                    if let median = r.medianHoursToSettle { text += ", after a median of \(n(median)) hours" }
                    out.append(text + ".")
                }
            }
        }
        if let plan = injury.plan, !plan.isEmpty {
            out.append("")
            out.append("## Plan")
            if !plan.setBy.isEmpty { out.append("Set by: \(plain(plan.setBy.split(whereSeparator: \.isNewline).joined(separator: " ")))") }
            if let visit = plan.nextVisit { out.append("Next visit: \(visit.readable).") }
            if let limits = ruleText(for: injury), let summary = ruleSummary(for: injury, days: r.days.count) {
                out.append("- Limits: \(limits)")
                if summary.sessions == 0 {
                    out.append("- No session loaded this injury in the period.")
                } else {
                    if plan.rule?.duringMax != nil {
                        out.append("- Pain during sets: over the limit in \(summary.duringOver) of \(summary.duringKnown) session\(summary.duringKnown == 1 ? "" : "s") with pain recorded on a set (\(summary.sessions) loaded it).")
                    }
                    if plan.rule?.settleHours != nil {
                        out.append("- Settling: past the time set in \(summary.settleOver) of \(summary.settleKnown) session\(summary.settleKnown == 1 ? "" : "s") where the readings show it either way (\(summary.sessions) loaded it).")
                    }
                }
            }
            let progress = milestones(for: injury)
            if !progress.isEmpty {
                out.append("- Milestones reached: \(progress.filter(\.isReached).count) of \(progress.count).")
                for item in progress {
                    let title = plain(item.milestone.title.split(whereSeparator: \.isNewline).joined(separator: " "))
                    let asks = item.milestone.exercise == nil ? "" : " (\(plain(milestoneText(item.milestone))))"
                    let stands = plain(item.sentence.split(whereSeparator: \.isNewline).joined(separator: " "))
                    out.append("  - \(title.isEmpty ? "Milestone" : title)\(asks). \(stands)")
                }
            }
        }
        if !injury.notes.isEmpty {
            out.append("")
            out.append("## Notes")
            out.append(plain(injury.notes))
        }
        out.append("")
        out.append("Written by Rehabit from what was logged. It reports numbers and counts; it is not an assessment or advice.")
        return out.joined(separator: "\n")
    }
}
