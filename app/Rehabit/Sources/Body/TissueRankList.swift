import RehabitCore
import SwiftUI

/// One tissue and side: its name, a bar against usual and the ratio ("1.3×").
/// The text alternative to the body map.
struct RatioRow: View {
    let week: TissueWeek
    let injured: Bool
    /// False with no usual week yet: the row gives this week's effective reps instead of a ratio.
    let compared: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        layout {
            HStack(spacing: 6) {
                if injured {
                    Image(systemName: "bandage.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Palette.injury)
                        .accessibilityHidden(true)
                }
                Text("\(Format.side(week.side)) \(week.tissue.name.lowercased())")
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            HStack(spacing: 10) {
                RatioBar(ratio: week.ratio)
                Text(value)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(week.ratio == nil ? .secondary : .primary)
                    .frame(minWidth: typeSize.isAccessibilitySize ? nil : 44, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Format.side(week.side)) \(week.tissue.name.lowercased())\(injured ? ", injured" : "")")
        .accessibilityValue(spoken)
    }

    private var value: String {
        if week.week <= 0 { return "none" }
        if let ratio = week.ratio { return Format.ratio(ratio) }
        return compared ? "new" : "\(Int(week.week.rounded()))"
    }

    private var spoken: String {
        let reps = "\(Int(week.week.rounded())) effective reps"
        if week.week <= 0 { return "no load this week" }
        if let ratio = week.ratio { return "\(Format.ratio(ratio)) usual, \(reps)" }
        return compared ? "new this week, \(reps)" : reps
    }
}

/// The ranked tissues: injured first, then by ratio. The first eight, with a
/// link to all of them.
struct TissueRankSection: View {
    let load: BodyLoad
    let onSelect: (TissueSide) -> Void
    static let shown = 8

    var body: some View {
        let ranked = load.ranked
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Tissues").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                InfoButton(topic: .usualWeek)
                Spacer()
            }
            .padding(.horizontal, 4)
            if ranked.isEmpty {
                Text("No load logged this week.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(ranked.prefix(Self.shown).enumerated()), id: \.element.id) { index, week in
                        if index > 0 { Divider().padding(.leading, 16) }
                        Button { onSelect(TissueSide(tissue: week.tissue.id, side: week.side)) } label: {
                            RatioRow(week: week, injured: load.isInjured(week.tissue.id, side: week.side), compared: load.compared)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tissue-row-\(week.id)")
                    }
                    Divider().padding(.leading, 16)
                    NavigationLink {
                        AllTissuesView(load: load, onSelect: onSelect)
                    } label: {
                        HStack {
                            Text("All tissues")
                            Spacer()
                            Text("\(ranked.count)").foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("all-tissues")
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tissue-ranking")
    }
}

/// Every loaded tissue and side, ranked the same way.
struct AllTissuesView: View {
    let load: BodyLoad
    let onSelect: (TissueSide) -> Void

    var body: some View {
        List(load.ranked) { week in
            Button { onSelect(TissueSide(tissue: week.tissue.id, side: week.side)) } label: {
                RatioRow(week: week, injured: load.isInjured(week.tissue.id, side: week.side), compared: load.compared)
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("All tissues")
        .navigationBarTitleDisplayMode(.inline)
    }
}
