import Foundation

/// The network, reduced to what Garmin needs, so the client can be tested
/// without one. The app supplies an implementation built on URLSession.
public protocol HTTPTransport: Sendable {
    func get(_ url: String, headers: [String: String]) async throws -> HTTPReply
    func post(_ url: String, headers: [String: String]) async throws -> HTTPReply
}

public struct HTTPReply: Sendable {
    public let status: Int
    public let body: Data
    public init(status: Int, body: Data) { self.status = status; self.body = body }
}

public struct GarminError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(description: String) { self.description = description }
}

/// Garmin's Personal API: each person makes a key in their own Garmin Connect
/// account, the key is exchanged for a token that lasts a day, and the token
/// reads that one account. There is no sign-in page and no shared secret, so
/// the key is typed in by the person and kept only on their device.
public actor GarminClient {
    public static let base = "https://personal.connectapi.garmin.com"
    private let key: String
    private let transport: HTTPTransport
    private let now: @Sendable () -> Date
    private var token: (value: String, expires: Date)?

    public init(apiKey: String, transport: HTTPTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.transport = transport; self.now = now
    }

    /// The time a token stops working, read from the token itself.
    static func expiry(ofToken token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text.append("=") }
        guard let data = Data(base64Encoded: text),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = (claims["exp"] as? NSNumber)?.doubleValue else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    private static func explain(_ status: Int) -> GarminError {
        switch status {
        case 401, 403: return GarminError(description: "Garmin refused the key. Check that it was pasted whole and has not been deleted in Garmin Connect.")
        case 429: return GarminError(description: "Garmin is limiting requests for now. Try again in a few minutes.")
        default: return GarminError(description: "Garmin answered with error \(status).")
        }
    }

    private func bearer(fresh: Bool = false) async throws -> String {
        // Renewed with an hour to spare, so a long read does not run out part way.
        if !fresh, let token, token.expires.timeIntervalSince(now()) > 3600 { return token.value }
        guard !key.isEmpty else { throw GarminError(description: "No Garmin key has been saved.") }
        let reply = try await transport.post(
            GarminClient.base + "/personalapitoken-service/personal-api/personal-api-key/token",
            headers: ["Authorization": "ApiKey " + key, "Accept": "*/*"])
        guard reply.status == 200 else { throw GarminClient.explain(reply.status) }
        let value = String(decoding: reply.body, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\r\t"))
        guard !value.isEmpty else { throw GarminError(description: "Garmin returned an empty token.") }
        token = (value, GarminClient.expiry(ofToken: value) ?? now().addingTimeInterval(2 * 3600))
        return value
    }

    private func json(_ path: String) async throws -> Any {
        var reply = try await transport.get(GarminClient.base + path,
                                            headers: ["Authorization": "Bearer " + (try await bearer()), "Accept": "application/json"])
        if reply.status == 401 {   // the token was revoked or expired early: get a new one once
            reply = try await transport.get(GarminClient.base + path,
                                            headers: ["Authorization": "Bearer " + (try await bearer(fresh: true)), "Accept": "application/json"])
        }
        if reply.status == 204 || (reply.status == 200 && reply.body.isEmpty) { return [Any]() }
        guard reply.status == 200 else { throw GarminClient.explain(reply.status) }
        guard let value = try? JSONSerialization.jsonObject(with: reply.body, options: [.fragmentsAllowed]) else {
            throw GarminError(description: "Garmin sent something that could not be read.")
        }
        return value
    }

    /// A file's bytes, such as an activity's original FIT (in a ZIP).
    private func file(_ path: String) async throws -> [UInt8] {
        var reply = try await transport.get(GarminClient.base + path,
                                            headers: ["Authorization": "Bearer " + (try await bearer()), "Accept": "*/*"])
        if reply.status == 401 {
            reply = try await transport.get(GarminClient.base + path,
                                            headers: ["Authorization": "Bearer " + (try await bearer(fresh: true)), "Accept": "*/*"])
        }
        guard reply.status == 200 else { throw GarminClient.explain(reply.status) }
        return [UInt8](reply.body)
    }

    /// The sets of a strength session as the watch recorded them, named from
    /// its per-exercise totals. Nil when the file cannot be read or the names
    /// cannot be matched to the sets with certainty.
    /// What reading a strength session's file gave.
    enum FileSets {
        case recorded([ImportedSet])
        /// The file was read, but its sets cannot be named with certainty: trying again will not help.
        case unmatched
        /// The file could not be downloaded or read: worth trying again later.
        case unavailable
    }

    /// The heart rate comes with either answer the file gives; it is empty for a file that cannot be read.
    func readSets(activityID: String, totals: [GarminSets.Totals], unit: WeightUnit) async -> (sets: FileSets, heart: HeartReading?) {
        guard let blob = try? await file("/download-service/files/activity/\(activityID)") else { return (.unavailable, nil) }
        guard let fit = try? FitDecoder.decode(blob) else { return (.unmatched, HeartReading()) }
        let heart = HeartReading(fit: fit)
        guard let sets = Self.named(GarminSets.recorded(fit), totals: totals, unit: unit) else { return (.unmatched, heart) }
        return (.recorded(sets), heart)
    }

    func recordedSets(activityID: String, totals: [GarminSets.Totals], unit: WeightUnit) async -> [ImportedSet]? {
        if case .recorded(let sets) = await readSets(activityID: activityID, totals: totals, unit: unit).sets { return sets }
        return nil
    }

    static func named(_ recorded: [GarminSets.Recorded], totals: [GarminSets.Totals], unit: WeightUnit) -> [ImportedSet]? {
        guard let names = GarminSets.names(for: recorded, totals: totals) else { return nil }
        // A cardio block timed inside a strength session (a bike, say) has no reps and no weight: not a set.
        return zip(recorded, names).filter { ($0.0.reps ?? 0) > 0 || ($0.0.weightKg ?? 0) > 0 }.map { set, code in
            var name = GarminClient.title(code)
            if let kg = set.weightKg, kg > GarminClient.maxAddedPullUpKg, ExerciseMatcher.pattern(for: name) == "pull_up" {
                name = "Lat Pulldown"
            }
            return ImportedSet(exercise: name, reps: set.reps.map(Double.init),
                               loadValue: set.weightKg.map { GarminClient.rounded($0, unit) }, loadUnit: unit,
                               durationSeconds: set.duration > 0 ? set.duration : nil, averageHeartRate: set.averageHR,
                               peakHeartRate: set.peakHR, restAfterSeconds: set.restAfter)
        }
    }

    /// Strength-session files read in one Garmin refresh at most.
    public static let downloadsPerRead = 15

    /// Whole plates and dumbbells: the nearest half pound, or tenth of a kilogram.
    static func rounded(_ kg: Double, _ unit: WeightUnit) -> Double {
        unit == .lb ? (kg / WeightUnit.lb.kilograms * 2).rounded() / 2 : (kg * 10).rounded() / 10
    }

    /// Checks that the key works, without reading any data.
    public func verify() async throws { _ = try await bearer(fresh: true) }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, !(value is Bool) else { return nil }
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }

    private static func dict(_ value: Any?, _ keys: String...) -> Any? {
        var current = value
        for key in keys { current = (current as? [String: Any])?[key] }
        return current
    }

    /// Steps, resting heart rate, sleep and overnight HRV for a range of days.
    /// A zero from Garmin is a watch that was not worn, not a measurement, so
    /// it is left out and the day stays missing.
    public func dailyMetrics(from: Day, through: Day) async throws -> [DailyMetric] {
        var out: [DailyMetric] = []
        func add(_ entry: Any, _ metric: String, _ value: Double?, scale: Double = 1) {
            guard let text = GarminClient.dict(entry, "calendarDate") as? String, let day = Day(String(text.prefix(10))),
                  let value, value > 0 else { return }
            out.append(DailyMetric(day: day, metric: metric, value: value * scale, source: GarminSource.sourceName))
        }
        var start = from
        while start <= through {   // four weeks at a time keeps each answer small
            let end = min(start.adding(27), through)
            let range = "startDate=\(start)&endDate=\(end)"
            let summaries = try await json("/usersummary-service/v2/dailysummaries?" + range)
            for entry in (GarminClient.dict(summaries, "data") as? [Any]) ?? (summaries as? [Any]) ?? [] {
                add(entry, MetricName.steps, GarminClient.number(GarminClient.dict(entry, "movement", "steps", "value")))
                add(entry, MetricName.restingHeartRate, GarminClient.number(GarminClient.dict(entry, "heartRate", "restingValue")))
            }
            let sleep = try await json("/sleep-service/sleep/dailySleepSummariesByDate?" + range)
            for entry in (sleep as? [Any]) ?? [] {
                add(entry, MetricName.sleepMinutes, GarminClient.number(GarminClient.dict(entry, "sleepTimeSeconds")), scale: 1.0 / 60)
            }
            let hrv = try await json("/hrv-service/hrv/daily/\(start)/\(end)")
            for entry in (GarminClient.dict(hrv, "hrvSummaries") as? [Any]) ?? [] {
                add(entry, MetricName.hrv, GarminClient.number(GarminClient.dict(entry, "lastNightAvg")))
            }
            start = end.adding(1)
        }
        return out
    }

    /// "DUMBBELL_BENCH_PRESS" as "Dumbbell Bench Press".
    static func title(_ code: String) -> String {
        code.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
    }

    /// "2026-11-09 17:05:12", a clock time where the watch was.
    static func localTime(_ text: String, zone: TimeZone) -> Date? {
        let parts = text.split(whereSeparator: { "-: T.".contains($0) }).compactMap { Int($0) }
        guard parts.count >= 5 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3],
                                                  minute: parts[4], second: parts.count > 5 ? parts[5] : 0))
    }

    /// A pull-up logged with more added weight than this is taken to be a
    /// pulldown stack, as the service does.
    static let maxAddedPullUpKg = 20.5

    /// Strength sessions only, from `workouts(from:through:zone:unit:)`.
    public func strengthWorkouts(from: Day, through: Day, zone: TimeZone, unit: WeightUnit) async throws -> [ImportedWorkout] {
        try await workouts(from: from, through: through, zone: zone, unit: unit).filter { $0.activity == nil }
    }

    /// Every session in a range of days. Strength training comes with sets:
    /// Garmin's listing gives totals for each exercise (sets, reps, total
    /// weight moved), not each set, so the reps are spread evenly over the
    /// sets and every set carries the average weight per rep. Weights arrive
    /// in grams. Anything else (a run, a ride, a walk, yoga) comes as an
    /// activity with its totals and no sets: distance in metres, duration in seconds.
    /// `needsSets` says which strength sessions (by Garmin id) still need their
    /// sets as recorded; for the others the original file is not downloaded.
    public func workouts(from: Day, through: Day, zone: TimeZone, unit: WeightUnit,
                         needsSets: (String) -> Bool = { _ in true },
                         maxDownloads: Int = .max) async throws -> [ImportedWorkout] {
        var out: [ImportedWorkout] = [], offset = 0
        // Files are downloaded a few at a time, and not at all once one fails:
        // a burst of downloads can be refused, and the rest wait for the next read.
        var downloads = 0, downloadsFailed = false
        let page = 100
        while true {
            let path = "/activitylist-service/activities/search/activities?start=\(offset)&limit=\(page)&startDate=\(from)&endDate=\(through)"
            let list = (try await json(path) as? [Any]) ?? []
            for activity in list {
                let type = (GarminClient.dict(activity, "activityType", "typeKey") as? String) ?? "other"
                // The moment it began is the watch's universal time; the day it belongs
                // to is the date on the clock where the watch was. Reading the local
                // clock time in this phone's zone put a session recorded on a trip
                // hours away from where it was.
                let localText = GarminClient.dict(activity, "startTimeLocal") as? String
                let utc = (GarminClient.dict(activity, "startTimeGMT") as? String)
                    .flatMap { GarminClient.localTime($0, zone: TimeZone(secondsFromGMT: 0) ?? zone) }
                guard let id = GarminClient.number(GarminClient.dict(activity, "activityId")),
                      let start = utc ?? localText.flatMap({ GarminClient.localTime($0, zone: zone) }) else { continue }
                let day = localText.flatMap { Day(String($0.prefix(10))) }
                let seconds = GarminClient.number(GarminClient.dict(activity, "duration")) ?? 0
                let named = (GarminClient.dict(activity, "activityName") as? String).flatMap { $0.isEmpty ? nil : $0 }
                guard type == "strength_training" else {
                    let summary = ActivitySummary(
                        type: type,
                        distanceMeters: GarminClient.number(GarminClient.dict(activity, "distance")),
                        averageHeartRate: GarminClient.number(GarminClient.dict(activity, "averageHR")),
                        maxHeartRate: GarminClient.number(GarminClient.dict(activity, "maxHR")),
                        calories: GarminClient.number(GarminClient.dict(activity, "calories")),
                        elevationGainMeters: GarminClient.number(GarminClient.dict(activity, "elevationGain")),
                        steps: GarminClient.number(GarminClient.dict(activity, "steps")))
                    out.append(ImportedWorkout(sourceID: String(Int64(id)), title: named ?? summary.name,
                                               start: start, end: start.addingTimeInterval(max(0, seconds)),
                                               activity: summary, day: day))
                    continue
                }
                var workout = ImportedWorkout(
                    sourceID: String(Int64(id)), title: named ?? "Strength",
                    start: start, end: start.addingTimeInterval(max(0, seconds)), day: day)
                let summaries = (GarminClient.dict(activity, "summarizedExerciseSets") as? [Any]) ?? []
                let totals = summaries.compactMap { x -> GarminSets.Totals? in
                    guard let sets = GarminClient.number(GarminClient.dict(x, "sets")), sets > 0 else { return nil }
                    let code = (GarminClient.dict(x, "subCategory") as? String) ?? (GarminClient.dict(x, "category") as? String) ?? "UNKNOWN"
                    return GarminSets.Totals(name: code, sets: Int(sets),
                                             reps: GarminClient.number(GarminClient.dict(x, "reps")).map { Int($0) },
                                             maxWeightGrams: GarminClient.number(GarminClient.dict(x, "maxWeight")))
                }
                let sourceID = String(Int64(id))
                if needsSets(sourceID), !downloadsFailed, downloads < maxDownloads {
                    downloads += 1
                    let read = await readSets(activityID: sourceID, totals: totals, unit: unit)
                    workout.heart = read.heart
                    switch read.sets {
                    case .recorded(let sets):
                        workout.sets = sets
                        out.append(workout)
                        continue
                    case .unmatched: workout.setsChecked = true
                    case .unavailable: downloadsFailed = true
                    }
                }
                // No sets as recorded: spread the totals, and say they are estimates.
                for exercise in summaries {
                    let reps = Int(GarminClient.number(GarminClient.dict(exercise, "reps")) ?? 0)
                    guard reps > 0 else { continue }
                    let sets = max(1, min(reps, Int(GarminClient.number(GarminClient.dict(exercise, "sets")) ?? 1)))
                    let code = (GarminClient.dict(exercise, "subCategory") as? String) ?? (GarminClient.dict(exercise, "category") as? String) ?? "UNKNOWN"
                    var name = GarminClient.title(code)
                    let volume = GarminClient.number(GarminClient.dict(exercise, "volume")) ?? 0
                    let averageKg = volume > 0 ? volume / Double(reps) / 1000 : nil
                    if let averageKg, averageKg > GarminClient.maxAddedPullUpKg, ExerciseMatcher.pattern(for: name) == "pull_up" {
                        name = "Lat Pulldown"
                    }
                    let load = averageKg.map { kg -> Double in
                        // Whole plates and dumbbells: the nearest half pound, or tenth of a kilogram.
                        unit == .lb ? (kg / WeightUnit.lb.kilograms * 2).rounded() / 2 : (kg * 10).rounded() / 10
                    }
                    for index in 0..<sets {
                        workout.sets.append(ImportedSet(
                            exercise: name, reps: Double(reps / sets + (index < reps % sets ? 1 : 0)),
                            loadValue: load, loadUnit: unit,
                            notes: "From Garmin totals: \(sets) sets, \(reps) reps, average weight.", estimated: true))
                    }
                }
                out.append(workout)
            }
            if list.count < page { break }
            offset += page
        }
        return out
    }
}

/// Garmin as a source of nightly and daily values.
public struct GarminSource: HealthSource {
    public static let sourceName = "garmin"
    public let name = GarminSource.sourceName
    private let client: GarminClient
    public init(client: GarminClient) { self.client = client }

    public func requestAccess() async throws -> Bool {
        try await client.verify()
        return true
    }

    public func dailyMetrics(from: Day, through: Day) async throws -> [DailyMetric] {
        try await client.dailyMetrics(from: from, through: through)
    }
}

extension AppModel {
    /// Brings in Garmin sessions from the last `days` days: strength training
    /// with its sets, and every other activity with its totals.
    /// Returns nil if the read failed; the reason is in `lastError`.
    @MainActor
    public func importGarminWorkouts(from client: GarminClient, days: Int = 90) async -> ImportSummary? {
        let today = Day(now(), in: zone)
        // Strength sessions still holding sets spread from totals, whose file has
        // not yet been read to a definite answer, are read again; while any of
        // the last 90 days remain, the read reaches back that far.
        let present = Dictionary(grouping: allSets.filter { $0.workoutID.hasPrefix(GarminSource.sourceName + ":") }, by: \.workoutID)
        let byID = Dictionary(workouts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func waiting(_ id: String) -> Bool {
            guard let workout = byID[id], workout.garminSetsChecked != true, let sets = present[id], !sets.isEmpty else { return false }
            return sets.allSatisfy(\.isEstimate)
        }
        // A session merged into a logged workout is read for its heart rate, if that was not kept before.
        let unheard = mergedSessions.filter { $0.id.hasPrefix(GarminSource.sourceName + ":") && !hasTrace($0.id) }
        let unheardIDs = Set(unheard.map(\.id)), foldedIDs = Set(mergedSessions.map(\.id))
        let furthest = unheard.map { today.days(since: $0.startDay) + 1 }.max() ?? 0
        let backlog = byID.keys.contains { waiting($0) && today.days(since: byID[$0]!.startDay) < 90 }
        let days = max(backlog || !profile.garminSetsBackfilled ? max(days, 90) : days, min(furthest, 400))
        do {
            let found = try await client.workouts(from: today.adding(-days), through: today,
                                                  zone: zone, unit: profile.unit, needsSets: { sourceID in
                let id = AppModel.importID(source: GarminSource.sourceName, sourceID: sourceID)
                if foldedIDs.contains(id) { return unheardIDs.contains(id) }
                guard byID[id] != nil else { return !((try? self.store.isDeleted(Workout.self, id: id)) ?? false) }
                return waiting(id)
            }, maxDownloads: GarminClient.downloadsPerRead)
            // The watch does not record which side a set was done on, and a
            // one-sided injury says nothing about it: the watch may hold either side.
            let summary = importWorkouts(found, source: GarminSource.sourceName, inferSide: false)
            if !profile.garminSetsBackfilled { var p = profile; p.garminSetsBackfilled = true; profile = p }
            mergeWhatIsClear()
            return summary
        } catch {
            lastError = String(describing: error)
            return nil
        }
    }

}
