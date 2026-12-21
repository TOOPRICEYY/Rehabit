import Foundation

/// Pain in a tissue that has no injury logged for it: a sore calf after a long
/// walk, a hip that aches on standing. The readings are kept as pain checks
/// so they travel with the export like any other, but they belong to a tissue
/// and a side instead of an injury, and nothing schedules questions for them.
public struct BodyPartPain: Identifiable, Equatable, Sendable {
    public let tissue: String
    public let side: Side
    /// Answered readings, oldest first.
    public let readings: [PainCheck]
    public var id: String { PainCheck.bodyPartKey(tissue: tissue, side: side) }
    public var last: PainCheck? { readings.last }
}

extension PainCheck {
    /// The key a body-part reading carries in place of an injury id.
    public static func bodyPartKey(tissue: String, side: Side) -> String { "body:\(tissue):\(side.rawValue)" }
}

extension AppModel {
    /// Records pain in a tissue with no injury logged for it. A flare-up is
    /// pain that came on now; otherwise it is the tissue's usual level.
    @discardableResult
    public func logBodyPartPain(tissue: String, side: Side, pain: Double, type: PainType? = nil, flare: Bool = false,
                                context: String = "", notes: String = "") -> PainCheck? {
        guard library.tissue(tissue) != nil else {
            lastError = "That body part is not in the library."
            return nil
        }
        guard let clean = AppModel.cleanPain(pain) else {
            lastError = "That pain value is not a number."
            return nil
        }
        let time = now()
        var check = PainCheck(injuryID: PainCheck.bodyPartKey(tissue: tissue, side: side), workoutID: nil,
                              moment: flare ? .flare : .baseline, dueAt: time, zone: zone, updatedAt: time)
        check.tissue = tissue; check.side = side
        check.pain = clean; check.painType = type
        check.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let said = context.trimmingCharacters(in: .whitespacesAndNewlines)
        check.context = said.isEmpty ? nil : said
        check.answeredAt = time
        attempt { try store.save(check) }
        reload()
        return check
    }

    /// Every body part with readings, the most recently logged first.
    public var bodyPartPain: [BodyPartPain] {
        let mine = checks.filter { $0.isBodyPart && $0.isAnswered && $0.pain != nil }
        let groups = Dictionary(grouping: mine) { PainCheck.bodyPartKey(tissue: $0.tissue ?? "", side: $0.side ?? .both) }
        return groups.values.compactMap { group -> BodyPartPain? in
            let sorted = group.sorted { ($0.answeredAt ?? $0.dueAt) < ($1.answeredAt ?? $1.dueAt) }
            guard let first = sorted.first, let tissue = first.tissue else { return nil }
            return BodyPartPain(tissue: tissue, side: first.side ?? .both, readings: sorted)
        }
        .sorted { ($0.last?.answeredAt ?? .distantPast) > ($1.last?.answeredAt ?? .distantPast) }
    }

    /// The readings for one body part, oldest first.
    public func bodyPartPain(tissue: String, side: Side) -> BodyPartPain? {
        bodyPartPain.first { $0.tissue == tissue && $0.side == side }
    }

    /// Removes one body-part reading logged by mistake. Injury readings are
    /// not removed here: they are answers to questions the schedule asked.
    public func deleteBodyPartReading(id: String) {
        guard checks.contains(where: { $0.id == id && $0.isBodyPart }) else { return }
        attempt { try store.delete(PainCheck.self, id: id, at: now()) }
        reload()
    }

    /// The active injuries on this side that already cover a tissue, so a
    /// reading can go to the injury instead.
    public func activeInjuries(covering tissue: String, side: Side) -> [Injury] {
        injuries.filter { $0.isActive && $0.tissues.contains(tissue)
            && ($0.side == .both || side == .both || $0.side == side) }
    }
}
