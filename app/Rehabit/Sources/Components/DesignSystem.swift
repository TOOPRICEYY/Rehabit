import RehabitCore
import SwiftUI

// MARK: - Colour roles

/// One place for what each colour means, so the same colour never means two things.
enum Palette {
    /// An injury: the bandage, the injured outline on the map, plan cards. Purple, so
    /// it is never confused with high load (orange).
    static let injury = Color.indigo
    static let success = Color.green
    static let warning = Color.orange
    /// Load against usual: blue below, grey around usual, amber then deep orange above.
    static func load(_ ratio: Double?) -> Color {
        guard let ratio else { return .secondary }
        switch ratio {
        case ..<0.8: return .blue
        case ..<1.2: return .gray
        case ..<1.5: return Color(red: 0.95, green: 0.65, blue: 0.1)
        default: return Color(red: 0.93, green: 0.4, blue: 0.1)
        }
    }
    static func pain(_ pain: Double?) -> Color { Format.painColor(pain) }
}

// MARK: - Cards

/// The card used for summaries that lead somewhere: an optional eyebrow and
/// title, a trailing accessory, and content.
struct DashboardCard<Content: View, Accessory: View>: View {
    var eyebrow: String? = nil
    var title: String? = nil
    var systemImage: String? = nil
    var tint: Color = .accentColor
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if eyebrow != nil || title != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(tint)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        if let eyebrow {
                            Text(eyebrow).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        if let title { Text(title).font(.headline) }
                    }
                    Spacer(minLength: 0)
                    accessory()
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension DashboardCard where Accessory == EmptyView {
    init(eyebrow: String? = nil, title: String? = nil, systemImage: String? = nil, tint: Color = .accentColor,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(eyebrow: eyebrow, title: title, systemImage: systemImage, tint: tint, accessory: { EmptyView() }, content: content)
    }
}

/// A number and what it counts, for rows of stats.
struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .fontDesign(.rounded)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A row of stat tiles that stacks when the words no longer fit side by side.
struct StatRow: View {
    let tiles: [(value: String, label: String)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { ForEach(tiles.indices, id: \.self) { StatTile(value: tiles[$0].value, label: tiles[$0].label) } }
            VStack(alignment: .leading, spacing: 10) { ForEach(tiles.indices, id: \.self) { StatTile(value: tiles[$0].value, label: tiles[$0].label) } }
        }
    }
}

/// A bar of load against usual, with a tick where usual is.
struct RatioBar: View {
    let ratio: Double?
    var width: CGFloat = 64

    var body: some View {
        let shown = min(max(ratio ?? 0, 0), 2.5) / 2.5
        ZStack(alignment: .leading) {
            Capsule().fill(Color(.tertiarySystemFill))
            Capsule().fill(Palette.load(ratio)).frame(width: width * shown)
            Rectangle().fill(Color.primary.opacity(0.5)).frame(width: 1.5).offset(x: width * 0.4)
        }
        .frame(width: width, height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Explanations, written once

/// The ideas the app needs to explain, each in one place behind an (i).
enum Explanation: String, Identifiable {
    case effectiveReps, usualWeek, limits, activityLoad, sameAsLast, stepWeighting, weightMoved, recoveryRange
    case sessionLoad, painAndLoad
    var id: String { rawValue }

    var title: String {
        switch self {
        case .effectiveReps: "Effective reps"
        case .usualWeek: "Your usual week"
        case .limits: "Limits"
        case .activityLoad: "Load from activities"
        case .sameAsLast: "Same as last"
        case .stepWeighting: "Steps and heart rate"
        case .weightMoved: "Weight moved"
        case .recoveryRange: "Your usual range"
        case .sessionLoad: "Session load"
        case .painAndLoad: "Pain and load"
        }
    }

    var text: String {
        switch self {
        case .effectiveReps:
            "One rep at your usual weight for that exercise counts as one. Heavier counts more (by the square of the ratio), lighter less. A 5-second hold counts as one rep. Both sides of a two-sided set count in full toward each side."
        case .usualWeek:
            "This week is the last 7 days. Usual is the 28 days before, as a weekly rate. A ratio of 1.0× means a usual week. It describes the week and does not warn of anything: weeks well above the usual one are common, and most pass without trouble."
        case .limits:
            "Limits come from you or your therapist. Each session that loads the injury is checked against them: the most pain during sets, and how soon pain settled back to its level before the session."
        case .activityLoad:
            "Runs, rides, pickleball and other sessions count from their kind, their length and, when known, heart rate and steps. Steps on foot that your step count already holds are not counted twice."
        case .sameAsLast:
            "Copies a number you gave in the last three days. Skipping leaves a question unanswered; it is never read as zero."
        case .stepWeighting:
            "Steps taken at a higher heart rate count for more: (heart rate − resting) ÷ (your walking heart rate − resting), between 0.3 and 4. Time inside recorded workouts is left out."
        case .weightMoved:
            "Load × reps of the sets that load the injury, in your unit, the same on both sides. A 5-second hold counts as a rep; a load shared by both sides counts half for each."
        case .recoveryRange:
            "Each line is the last five weeks. The band is your usual range: the middle 80 percent of the 28 days before this week. A reading is marked when this week's average is outside it. It describes; it does not say whether to train."
        case .painAndLoad:
            "Each site has its pain above and its own load below, on the same days. They are together so the dates can be compared, and that is all: one site whose pain rises with its load may be chance, so look at every site before reading anything into one."
        case .sessionLoad:
            "How hard each session felt (0 to 10) times its minutes, added up over the week. Only sessions given an effort count, so it is shown once at least half of them have one."
        }
    }
}

/// An (i) that opens one explanation in a small popover.
struct InfoButton: View {
    let topic: Explanation
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(systemName: "info.circle").imageScale(.medium)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("About \(topic.title.lowercased())")
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 8) {
                Text(topic.title).font(.headline)
                Text(topic.text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(idealWidth: 320)
            .presentationCompactAdaptation(.popover)
        }
    }
}
