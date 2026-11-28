import Foundation

/// Daily values from health sources, body weight, and records going out of and
/// coming into the store.
extension AppModel {
    // MARK: Health


    /// Reads the last `days` days from a health source. Returns how many values
    /// were stored, or nil if access was unavailable or the read failed.
    @MainActor
    @discardableResult
    public func importHealth(from source: HealthSource, days: Int = 60) async -> Int? {
        let today = Day(now(), in: zone)
        lastError = nil
        do {
            guard try await source.requestAccess() else { return nil }
            let metrics = try await source.dailyMetrics(from: today.adding(-days), through: today)
            try store.save(metrics, at: now())
            history = nil; massSeries = nil
            revision += 1
            return metrics.filter { $0.value.isFinite }.count
        } catch {
            lastError = String(describing: error)
            return nil
        }
    }

    public func dailyMetrics(_ metric: String) -> [DailyMetric] { (try? store.dailyMetrics(metric)) ?? [] }

    /// Stores daily values worked out on the phone (such as the heart-rate
    /// weighting of steps). A value for the same day, metric and source is replaced.
    public func saveDailyMetrics(_ metrics: [DailyMetric]) {
        let usable = metrics.filter { $0.value.isFinite }
        guard !usable.isEmpty else { return }
        attempt { try store.save(usable, at: now()) }
        history = nil; massSeries = nil
        revision += 1
    }

    // MARK: Body weight

    /// Body weight by day, oldest first: one value a day, the one typed in if
    /// there is one, else the mean of what devices reported.
    public var bodyweightHistory: [(day: Day, kg: Double)] {
        if let massSeries { return massSeries }
        var typed: [Day: Double] = [:], measured: [Day: [Double]] = [:]
        // A reading no body weighs (a scale's error, a unit mixed up) is not used, as none can be typed.
        for m in dailyMetrics(MetricName.bodyMass) where m.value > 0 && m.value < 500 {
            if m.source == MetricName.manualSource { typed[m.day] = m.value } else { measured[m.day, default: []].append(m.value) }
        }
        var byDay = measured.mapValues { $0.reduce(0, +) / Double($0.count) }
        for (day, kg) in typed { byDay[day] = kg }
        let series = byDay.sorted { $0.key < $1.key }.map { (day: $0.key, kg: $0.value) }
        massSeries = series
        return series
    }

    /// Body weight on a day: the latest reading on or before it; before the
    /// first reading, that first one; with no readings, the weight in the
    /// profile. So a weight entered today does not rewrite what a push-up
    /// weighed last spring once there are readings from then.
    public func bodyweightKg(on day: Day) -> Double? {
        let series = bodyweightHistory
        guard let first = series.first else { return profile.bodyweightKg }
        var low = 0, high = series.count - 1, found = first.kg
        while low <= high {
            let mid = (low + high) / 2
            if series[mid].day <= day { found = series[mid].kg; low = mid + 1 } else { high = mid - 1 }
        }
        return found
    }

    /// The profile as it was on a day: its body weight is that day's.
    func profile(on day: Day) -> Profile {
        var dated = profile
        dated.bodyweightKg = bodyweightKg(on: day)
        return dated
    }

    /// Records body weight for a day (today if none is given). The latest
    /// reading is also the profile's weight, which other devices and the Mac read.
    public func logBodyweight(_ kg: Double, on day: Day? = nil) {
        guard kg.isFinite, kg > 0, kg < 500 else {
            lastError = "That body weight is not a usable number."
            return
        }
        let day = day ?? Day(now(), in: zone)
        attempt { try store.save([DailyMetric(day: day, metric: MetricName.bodyMass, value: kg, source: MetricName.manualSource)], at: now()) }
        massSeries = nil; history = nil
        if let latest = bodyweightHistory.last, latest.day <= day || profile.bodyweightKg == nil {
            profile.bodyweightKg = latest.kg
        }
        revision += 1
    }

    public func exportJSON() -> Data? { try? store.snapshotJSON(at: now()) }
    /// The records an export holds, read now; `Store.encodeSnapshot` turns them into the file.
    public func exportSnapshot() -> Snapshot? { try? store.snapshot(at: now()) }

    public func merge(_ data: Data) -> Int {
        var changed = 0
        attempt { changed = try store.merge(try Store.decodeSnapshot(data)) }
        profile = store.profile
        reload()
        reapplyImportedSides()
        return changed
    }

    // MARK: Records prepared away from the phone

    /// The records in a file that would add to or change what is held here.
    /// Nothing is stored. Throws if the file cannot be read as Rehabit records.
    public func incoming(_ data: Data) throws -> IncomingRecords {
        let file = try Store.decodeSnapshot(data)
        return IncomingRecords(injuries: try store.arriving(file.injuries, reviving: false),
                               workouts: try store.arriving(file.workouts, reviving: false),
                               sets: try store.arriving(file.sets, reviving: false).count,
                               painChecks: try store.arriving(file.painChecks, reviving: false).count,
                               routines: try store.arriving(file.routines, reviving: false),
                               unreadable: file.unreadable.count)
    }

    /// Stores the records `incoming` listed. Such a file can add records and
    /// change them, and nothing else: its deletions, profile and daily values
    /// are ignored, so a file made elsewhere cannot remove anything or alter
    /// settings. Returns how many records changed; a failure is in `lastError`.
    @discardableResult
    public func takeIn(_ data: Data) -> Int {
        var changed = 0
        attempt {
            let file = try Store.decodeSnapshot(data)
            changed = try store.merge(Snapshot(
                schemaVersion: file.schemaVersion, exportedAt: file.exportedAt, profile: profile,
                workouts: try store.arriving(file.workouts, reviving: false),
                sets: try store.arriving(file.sets, reviving: false),
                injuries: try store.arriving(file.injuries, reviving: false),
                painChecks: try store.arriving(file.painChecks, reviving: false),
                routines: try store.arriving(file.routines, reviving: false),
                dailyMetrics: [], tombstones: []))
        }
        reload()
        reapplyImportedSides()
        return changed
    }
}

/// Records prepared away from the phone (by Claude on the Mac, for one) and
/// left for the app to take in: only those that would add to or change the
/// store, so a file already taken in lists nothing.
public struct IncomingRecords: Equatable, Sendable {
    public var injuries: [Injury] = []
    public var workouts: [Workout] = []
    public var sets = 0
    public var painChecks = 0
    public var routines: [Routine] = []
    /// Records in the file this version of the app could not read. They are left out.
    public var unreadable = 0
    public var isEmpty: Bool { injuries.isEmpty && workouts.isEmpty && sets == 0 && painChecks == 0 && routines.isEmpty }
    public var count: Int { injuries.count + workouts.count + sets + painChecks + routines.count }
}
