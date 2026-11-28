import RehabitCore
import SwiftUI

/// How a connection is doing, in a few words, and whether it is working.
struct ConnectionStatus: Equatable {
    var text: String
    var on: Bool

    @MainActor static func health(_ log: RefreshLog, now: Date) -> ConnectionStatus {
        refreshed(.health, connected: log.healthConnected, log: log, now: now)
    }

    @MainActor static func garmin(_ log: RefreshLog, now: Date) -> ConnectionStatus {
        refreshed(.garmin, connected: log.garminConnected, log: log, now: now)
    }

    @MainActor private static func refreshed(_ source: AutoRefresh.Source, connected: Bool, log: RefreshLog, now: Date) -> ConnectionStatus {
        guard connected else { return .init(text: "Not connected", on: false) }
        if log.running.contains(source) { return .init(text: "Updating…", on: true) }
        if log.failed.contains(source) { return .init(text: "Not updated", on: false) }
        if let last = log.lastRun[source] { return .init(text: "Updated \(ago(last, now: now))", on: true) }
        return .init(text: "Connected", on: true)
    }

    static func hevy(imported: Bool, now: Date) -> ConnectionStatus {
        if let last = HevyImportView.lastImport { return .init(text: "Imported \(ago(last, now: now))", on: true) }
        return imported ? .init(text: "Imported", on: true) : .init(text: "Not imported", on: false)
    }

    @MainActor static func mac(_ sync: MacSync, now: Date) -> ConnectionStatus {
        if let waiting = sync.inbox { return .init(text: "\(waiting.count) to review", on: true) }
        guard sync.isSetUp else { return .init(text: "Off", on: false) }
        if sync.busy { return .init(text: "Syncing…", on: true) }
        if sync.lastError != nil { return .init(text: "Not synced", on: false) }
        if let last = sync.lastSync { return .init(text: "Synced \(ago(last, now: now))", on: true) }
        return .init(text: "On", on: true)
    }

    /// "just now", "12 min ago", "3 h ago", "yesterday", "4 days ago".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        let days = Day(now).number - Day(date).number
        return days <= 1 ? "yesterday" : "\(days) days ago"
    }
}

/// A green or grey dot and the status words.
struct StatusLine: View {
    let status: ConnectionStatus
    var font: Font = .subheadline
    /// An accessibility identifier for a status shown on its own (on a connection's page).
    var id: String?

    var body: some View {
        let line = HStack(spacing: 6) {
            Circle()
                .fill(status.on ? Palette.success : Color(.systemGray3))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(status.text).font(font).foregroundStyle(.secondary)
        }
        if let id {
            line.accessibilityElement(children: .ignore)
                .accessibilityLabel(status.text)
                .accessibilityAddTraits(.isStaticText)
                .accessibilityIdentifier(id)
        } else {
            line
        }
    }
}

/// One connection in Settings: its name, and its status on the trailing side
/// (under the name at the largest text sizes). The status is worked out again each minute.
struct ConnectionRow: View {
    let title: String
    let systemImage: String
    var tint: Color = .accentColor
    let status: @MainActor (Date) -> ConnectionStatus
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = status(context.date)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(tint)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                StatusLine(status: now)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(now.text)
        }
    }
}
