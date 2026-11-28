import Foundation
import RehabitCore
import Security
import SwiftUI

/// The network for Garmin, on URLSession. Nothing is cached or stored: the
/// answers hold health data and the requests hold a token.
struct URLSessionTransport: HTTPTransport {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    private func send(_ method: String, _ url: String, _ headers: [String: String]) async throws -> HTTPReply {
        guard let address = URL(string: url) else { throw GarminError(description: "Bad address.") }
        var request = URLRequest(url: address)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSessionTransport.session.data(for: request)
        return HTTPReply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }

    func get(_ url: String, headers: [String: String]) async throws -> HTTPReply { try await send("GET", url, headers) }
    func post(_ url: String, headers: [String: String]) async throws -> HTTPReply { try await send("POST", url, headers) }
}

/// One secret in the iPhone's Keychain: encrypted by the system, readable only
/// by this app while the phone is unlocked, and left out of backups to other devices.
enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.gabrielprice.rehabit",
         kSecAttrAccount as String: name]
    }

    static func read(_ name: String) -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Replaces the secret in place, so a failed write never loses the old one.
    @discardableResult
    static func write(_ name: String, _ value: String) -> Bool {
        let data = Data(value.utf8)
        let updated = SecItemUpdate(query(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var q = query(name)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ name: String) { SecItemDelete(query(name) as CFDictionary) }
}

enum GarminAccount {
    static let keyName = "garmin-personal-api-key"
    static var isConnected: Bool { Keychain.read(keyName) != nil }
    static func client() -> GarminClient? {
        Keychain.read(keyName).map { GarminClient(apiKey: $0, transport: URLSessionTransport()) }
    }
}

/// What each source last did, for the Settings rows and pages. Kept in
/// UserDefaults and mirrored here so the screens update as a refresh ends.
@MainActor
@Observable
final class RefreshLog {
    static let shared = RefreshLog()

    private(set) var lastRun: [AutoRefresh.Source: Date] = [:]
    private(set) var lastResult: [AutoRefresh.Source: String] = [:]
    /// The last attempt failed or was skipped (the result says why).
    private(set) var failed: Set<AutoRefresh.Source> = []
    private(set) var running: Set<AutoRefresh.Source> = []
    private(set) var healthConnected: Bool
    /// When the heart-rate weighting of steps last stored anything, and for how many days.
    private(set) var stepWeighting: (date: Date, days: Int)?

    private let defaults = UserDefaults.standard

    private init() {
        healthConnected = defaults.bool(forKey: AutoRefresh.healthConnectedKey)
        for source in AutoRefresh.Source.allCases {
            lastRun[source] = defaults.object(forKey: "auto-last-run-\(source.rawValue)") as? Date
            lastResult[source] = defaults.string(forKey: "auto-last-result-\(source.rawValue)")
            if defaults.bool(forKey: "auto-failed-\(source.rawValue)") { failed.insert(source) }
        }
        if let date = defaults.object(forKey: "step-weight-last-run") as? Date {
            stepWeighting = (date, defaults.integer(forKey: "step-weight-days"))
        }
    }

    func record(_ source: AutoRefresh.Source, _ text: String, ranAt: Date?) {
        if let ranAt {
            lastRun[source] = ranAt
            defaults.set(ranAt, forKey: "auto-last-run-\(source.rawValue)")
        }
        lastResult[source] = text
        defaults.set(text, forKey: "auto-last-result-\(source.rawValue)")
        if ranAt == nil { failed.insert(source) } else { failed.remove(source) }
        defaults.set(ranAt == nil, forKey: "auto-failed-\(source.rawValue)")
    }

    func setHealthConnected(_ on: Bool) {
        healthConnected = on
        defaults.set(on, forKey: AutoRefresh.healthConnectedKey)
    }

    func stepWeightingRan(days: Int, at date: Date = Date()) {
        stepWeighting = (date, days)
        defaults.set(date, forKey: "step-weight-last-run")
        defaults.set(days, forKey: "step-weight-days")
    }

    /// Whether a Garmin key is on this phone. Read from the Keychain when
    /// Settings opens (`checkGarmin`), not on every render.
    private(set) var garminConnected = false
    func checkGarmin() { garminConnected = GarminAccount.isConnected }
    func setGarminConnected(_ on: Bool) { garminConnected = on }

    /// Marks a source busy; false if it already is.
    func begin(_ source: AutoRefresh.Source) -> Bool { running.insert(source).inserted }
    func end(_ source: AutoRefresh.Source) { running.remove(source) }
}

/// Refreshes every connected source when the app comes to the front, at most
/// every two hours each, and on "Refresh now": Apple Health (once connected
/// from Settings) and Garmin (recovery values and sessions: strength, runs,
/// rides, walks). The first read of a source covers 90 days; later ones go
/// back to two days before the last good read, and never less than 14 days.
/// Reading the same day or session twice adds nothing. Each source runs on its
/// own, so one failing does not stop the other. The automatic refresh never
/// shows a permission sheet: when Apple Health would ask, it skips with a note.
@MainActor
enum AutoRefresh {
    enum Source: String, CaseIterable {
        case health, garmin
        var title: String { self == .health ? "Apple Health" : "Garmin" }
    }

    static let interval: TimeInterval = 2 * 3600
    static let firstDays = 90
    static let healthConnectedKey = "health-connected"
    private static var log: RefreshLog { .shared }

    static var healthConnected: Bool { log.healthConnected }

    /// Days to read: 90 the first time, else back to two days before the last
    /// good read (late-syncing values), and at least 14.
    static func window(_ source: Source, now: Date = Date()) -> Int {
        guard let last = log.lastRun[source] else { return firstDays }
        let since = Day(now).number - Day(last).number
        return max(14, since + 2)
    }

    static func runIfDue(_ model: AppModel, now: Date = Date()) {
        guard !Demo.isRunning else { return }
        for source in Source.allCases where !log.running.contains(source) {
            if let last = log.lastRun[source], now.timeIntervalSince(last) < interval { continue }
            switch source {
            case .health: guard healthConnected else { continue }
            case .garmin: guard GarminAccount.isConnected else { continue }
            }
            Task { await refresh(source, model, interactive: false, now: now) }
        }
    }

    /// One refresh of one source. `interactive` is a tap: Apple Health may then
    /// show its sheet for the daily values. Workouts and heart rate are asked
    /// for only from their own row (`allowHealthSessions`).
    static func refresh(_ source: Source, _ model: AppModel, interactive: Bool, now: Date = Date()) async {
        guard log.begin(source) else { return }
        defer { log.end(source) }
        let days = window(source, now: now)
        switch source {
        case .health: await refreshHealth(model, days: days, interactive: interactive, now: now)
        case .garmin: await refreshGarmin(model, days: days, now: now)
        }
    }

    /// The first tap on Connect: asks for the daily values, then reads them.
    static func connectHealth(_ model: AppModel) async {
        guard HealthKitSource.isAvailable else {
            log.record(.health, "Health data is not available on this device.", ranAt: nil)
            return
        }
        log.setHealthConnected(true)
        await refresh(.health, model, interactive: true)
    }

    /// The tap on "Allow workouts and heart rate": the second sheet, then a read.
    static func allowHealthSessions(_ model: AppModel) async {
        try? await HealthKitSource().requestActivityAccess()
        guard log.begin(.health) else { return }
        defer { log.end(.health) }
        if let text = await readHealthSessions(model, days: window(.health)) {
            log.record(.health, text.prefix(1).uppercased() + text.dropFirst() + ".", ranAt: Date())
        }
    }

    private static func refreshHealth(_ model: AppModel, days: Int, interactive: Bool, now: Date) async {
        let source = HealthKitSource(prompting: interactive)
        if !interactive, await source.needsPermission(for: HealthKitSource.dailyTypes) {
            log.record(.health, "Apple Health is asking for permission again. Tap Refresh now to allow it.", ranAt: nil)
            return
        }
        let count = await model.importHealth(from: source, days: days)
        guard let count else {
            log.record(.health, "Could not read Health: \(model.lastError ?? "not available or not allowed").", ranAt: nil)
            return
        }
        let extras = await readHealthSessions(model, days: days)
        let parts = [count > 0 ? "\(count) daily values read" : nil, extras].compactMap { $0 }
        if interactive, count == 0, log.lastRun[.health] == nil {
            // Apple does not tell an app whether reading was refused; refused and empty look the same.
            log.record(.health, "Nothing was returned. If you expected data, allow Rehabit in the Health app under Sharing, then Apps.", ranAt: now)
            return
        }
        log.record(.health, parts.isEmpty ? "Nothing new." : sentence(parts.joined(separator: "; ")), ranAt: now)
    }

    private static func refreshGarmin(_ model: AppModel, days: Int, now: Date) async {
        guard let client = GarminAccount.client() else {
            log.record(.garmin, "No Garmin key on this phone.", ranAt: nil)
            return
        }
        let values = await model.importHealth(from: GarminSource(client: client), days: days)
        let sessions = await model.importGarminWorkouts(from: client, days: days)
        guard let sessions else {
            log.record(.garmin, "Could not read Garmin: \(model.lastError ?? "no reason given").", ranAt: nil)
            return
        }
        var parts: [String] = []
        if sessions.workoutsAdded > 0 { parts.append(Format.count(sessions.workoutsAdded, "strength session")) }
        if sessions.activitiesAdded > 0 {
            parts.append("\(sessions.activitiesAdded) \(sessions.activitiesAdded == 1 ? "other activity" : "other activities")")
        }
        if let values, values > 0 { parts.append("\(values) daily values") }
        var text = parts.isEmpty ? "Nothing new." : sentence(parts.joined(separator: ", ") + " added")
        if sessions.activitiesUpdated > 0 { text += " \(sessions.activitiesUpdated) changed on Garmin were updated." }
        if !sessions.unmapped.isEmpty { text += " Not counted toward load: " + sessions.unmapped.joined(separator: ", ") + "." }
        log.record(.garmin, text, ranAt: now)
    }

    private static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() + "." }

    /// Workouts recorded in Apple Health (pickleball from an Apple Watch, say),
    /// and the heart-rate weighting of steps. These need a second permission,
    /// which is never asked here: without it they are skipped with a note.
    /// Nil when there is nothing to say.
    static func readHealthSessions(_ model: AppModel, days: Int) async -> String? {
        let source = HealthKitSource()
        guard !(await source.needsPermission(for: HealthKitSource.activityTypes)) else {
            return "workouts and heart rate not allowed yet"
        }
        let today = Day(Date())
        guard let found = try? await source.workouts(from: today.adding(-days), through: today) else { return nil }
        // A session a Garmin watch also recorded is Garmin's.
        let garmin = model.workouts.filter { $0.id.hasPrefix(GarminSource.sourceName + ":") }
        let fresh = found.filter { item in
            !garmin.contains { other in
                let end = item.end ?? item.start, otherEnd = other.end ?? other.start
                let shared = min(end, otherEnd).timeIntervalSince(max(item.start, other.start))
                return shared > 0.5 * max(60, end.timeIntervalSince(item.start))
            }
        }
        let summary = model.importWorkouts(fresh, source: "apple_health", inferSide: false)
        let weighted = await StepWeightRefresh.run(model)
        var parts: [String] = []
        if summary.activitiesAdded > 0 { parts.append("\(summary.activitiesAdded) \(summary.activitiesAdded == 1 ? "workout" : "workouts") added") }
        if summary.activitiesUpdated > 0 { parts.append("\(summary.activitiesUpdated) updated") }
        if let weighted { parts.append(weighted) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
