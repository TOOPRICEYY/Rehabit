import RehabitCore
import SwiftUI

/// Everything the Body tab draws for one week, worked out once. Building it
/// reads the whole ledger plus the walking and activity history (several SQL
/// queries), so views read a snapshot instead of asking the model per region.
struct BodyLoad {
    let weeks: [TissueWeek]
    let maxWeek: Double
    let injured: [String: Set<Side>]
    /// False until there is a usual week to compare with.
    let compared: Bool
    /// The last day of the week shown.
    let end: Day
    private let byID: [String: TissueWeek]
    let setsByRegion: [(region: String, sets: Int)]
    /// For the week ending today: tissues outside their own usual range.
    private let notes: [String: TissueWeekNote.Reading]

    init(model: AppModel, weeksAgo: Int) {
        weeks = model.tissueWeeks(weeksAgo: weeksAgo)
        maxWeek = weeks.map(\.week).max() ?? 0
        injured = model.injuredTissueSides
        compared = model.hasUsualWeek
        var byID: [String: TissueWeek] = [:]
        for week in weeks { byID[week.id] = week }
        self.byID = byID
        var notes: [String: TissueWeekNote.Reading] = [:]
        if weeksAgo == 0 { for note in model.notableTissueWeeks() { notes[note.id] = note.reading } }
        self.notes = notes
        // Working sets per region, for lifters: "Thigh 22 · Hip 14".
        setsByRegion = model.weekSummary(weeksAgo: weeksAgo).setsByRegion
            .filter { $0.value > 0 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { ($0.key, $0.value) }
        // The load window ends today, or on a later day a session was already logged on.
        let latest = (model.workouts.map(\.startDay) + [model.active?.startDay].compactMap { $0 }).max()
        end = max(Day(Date()), latest ?? Day(Date())).adding(-7 * weeksAgo)
    }

    /// The week for one tissue and side. A "both" entry, from data made elsewhere, counts for either side.
    func week(_ tissue: String, side: Side) -> TissueWeek? {
        byID[tissue + "|" + side.rawValue] ?? byID[tissue + "|" + Side.both.rawValue]
    }

    func note(_ week: TissueWeek) -> TissueWeekNote.Reading? { notes[week.id] }

    func isInjured(_ tissue: String, side: Side) -> Bool { injured[tissue]?.contains(side) == true }

    /// Injured tissues first, then the most loaded against usual (or, with no
    /// usual week, by this week's load). Tissues with no load are left out unless injured.
    var ranked: [TissueWeek] {
        weeks.filter { $0.week > 0 || isInjured($0.tissue.id, side: $0.side) }
            .sorted(by: rankedBefore)
    }

    /// The ranked list as rows: left and right in one row when neither is
    /// injured and their weeks (and ratios) are within about 10% of each other.
    var rankedRows: [TissueRankItem] {
        let list = ranked
        var bySide: [String: [TissueWeek]] = [:]
        for week in list { bySide[week.tissue.id, default: []].append(week) }
        var done = Set<String>(), out: [TissueRankItem] = []
        for week in list where !done.contains(week.tissue.id) {
            let pair = bySide[week.tissue.id] ?? []
            if pair.count == 2, let other = pair.first(where: { $0.side != week.side }),
               Set(pair.map(\.side)) == [.left, .right],
               !pair.contains(where: { isInjured($0.tissue.id, side: $0.side) }),
               Self.close(week.week, other.week), Self.close(week.ratio, other.ratio) {
                done.insert(week.tissue.id)
                out.append(TissueRankItem(week: week, both: true, injured: false, note: note(week) ?? note(other)))
            } else {
                out.append(TissueRankItem(week: week, both: false, injured: isInjured(week.tissue.id, side: week.side),
                                          note: note(week)))
            }
        }
        return out
    }

    private static func close(_ a: Double?, _ b: Double?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return abs(x - y) <= 0.1 * max(abs(x), abs(y), 0.0001)
        default: return false
        }
    }

    private func rankedBefore(_ a: TissueWeek, _ b: TissueWeek) -> Bool {
        let ia = isInjured(a.tissue.id, side: a.side), ib = isInjured(b.tissue.id, side: b.side)
        if ia != ib { return ia }
        switch (a.ratio, b.ratio) {
        case let (x?, y?) where x != y: return x > y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return (a.week, b.tissue.name) > (b.week, a.tissue.name)
        }
    }

    /// "Nov 22 – Nov 28".
    var range: String {
        let endDate = end.start()
        let startDate = end.adding(-6).start()
        return "\(startDate.formatted(.dateTime.month(.abbreviated).day())) – \(endDate.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

/// Keeps the last snapshot for as long as nothing it was built from has
/// changed. A plain class held in `@State`, so filling it does not re-render.
final class BodyLoadCache {
    struct Key: Equatable {
        let revision: Int
        let tick: Int
        let weeksAgo: Int
        let activeID: String?
        let activeCount: Int
        let activeDone: Int
    }

    private var key: Key?
    private var value: BodyLoad?

    func load(_ model: AppModel, weeksAgo: Int) -> BodyLoad {
        // The workout in progress counts as load; a set added or ticked done changes it.
        let key = Key(revision: model.revision, tick: model.tick, weeksAgo: weeksAgo, activeID: model.active?.id,
                      activeCount: model.activeSets.count, activeDone: model.activeSets.lazy.filter(\.isDone).count)
        if key == self.key, let value { return value }
        let fresh = BodyLoad(model: model, weeksAgo: weeksAgo)
        self.key = key
        value = fresh
        return fresh
    }
}

/// A row of the ranked list: one tissue and side, or left and right together.
struct TissueRankItem: Identifiable {
    /// The side with more load, or the only one.
    let week: TissueWeek
    /// Left and right shown as one: "Quadriceps (both)".
    let both: Bool
    let injured: Bool
    let note: TissueWeekNote.Reading?
    var id: String { both ? week.tissue.id + "|both" : week.id }
    var name: String {
        both ? "\(week.tissue.name) (both)" : "\(Format.side(week.side)) \(week.tissue.name.lowercased())"
    }
}
