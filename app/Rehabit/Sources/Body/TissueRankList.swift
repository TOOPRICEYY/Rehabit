import RehabitCore
import SwiftUI

/// One tissue and side (or both sides together): its name, a bar against
/// usual and the ratio ("1.3×"). The text alternative to the body map.
/// With no usual week to compare with yet, it says "baseline building" instead of a bar.
struct RatioRow: View {
    let item: TissueRankItem
    @Environment(\.dynamicTypeSize) private var typeSize

    private var week: TissueWeek { item.week }
    /// Loaded, with too short a record for a usual week.
    private var building: Bool { week.week > 0 && week.usualWeek == nil }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        layout {
            HStack(spacing: 6) {
                if item.injured {
                    Image(systemName: "bandage.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Palette.injury)
                        .accessibilityHidden(true)
                }
                Text(item.name)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            HStack(spacing: 10) {
                if building {
                    Text("Baseline still building").font(.footnote).foregroundStyle(.secondary)
                } else {
                    if let note = item.note {
                        Image(systemName: note == .above ? "arrow.up" : "arrow.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Palette.load(week.ratio))
                            .accessibilityHidden(true)
                    }
                    RatioBar(ratio: week.ratio)
                    Text(value)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(week.ratio == nil ? .secondary : .primary)
                        .frame(minWidth: typeSize.isAccessibilitySize ? nil : 44, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name)\(item.injured ? ", injured" : "")")
        .accessibilityValue(spoken)
    }

    private var value: String {
        if week.week <= 0 { return "none" }
        return week.ratio.map(Format.ratio) ?? (week.isNew ? "new" : "")
    }

    private var spoken: String {
        let reps = "\(Int(week.week.rounded())) effective reps"
        if week.week <= 0 { return "no load this week" }
        let own = item.note.map { ", \($0 == .above ? "above" : "below") its own usual range" } ?? ""
        if let ratio = week.ratio { return "\(Format.ratio(ratio)) usual\(own), \(reps)" }
        return week.isNew ? "new this week, \(reps)" : "\(reps), baseline still building"
    }
}

/// The ranked tissues: injured first, then by ratio. The first eight, with a
/// link to all of them. Above them, for lifters, working sets per region.
struct TissueRankSection: View {
    let load: BodyLoad
    let onSelect: (TissueSide) -> Void
    static let shown = 8

    var body: some View {
        let rows = load.rankedRows
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Tissues").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                InfoButton(topic: .usualWeek)
                Spacer()
            }
            .padding(.horizontal, 4)
            if !load.setsByRegion.isEmpty {
                Text("Sets: " + load.setsByRegion.map { "\($0.region.capitalized) \($0.sets)" }.joined(separator: " · "))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityLabel("Working sets this week: " + load.setsByRegion.map { "\($0.region) \($0.sets)" }.joined(separator: ", "))
                    .accessibilityIdentifier("sets-by-region")
            }
            if rows.isEmpty {
                Text("No load logged this week.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.prefix(Self.shown).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().padding(.leading, 16) }
                        Button { onSelect(TissueSide(tissue: item.week.tissue.id, side: item.week.side)) } label: {
                            RatioRow(item: item)
                                .padding(.horizontal, 16).padding(.vertical, 11)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tissue-row-\(item.id)")
                    }
                    Divider().padding(.leading, 16)
                    NavigationLink {
                        AllTissuesView(rows: rows, onSelect: onSelect)
                    } label: {
                        HStack {
                            Text("All tissues")
                            Spacer()
                            Text("\(rows.count)").foregroundStyle(.secondary).monospacedDigit()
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

/// Every loaded tissue, ranked the same way.
struct AllTissuesView: View {
    let rows: [TissueRankItem]
    let onSelect: (TissueSide) -> Void

    var body: some View {
        List(rows) { item in
            Button { onSelect(TissueSide(tissue: item.week.tissue.id, side: item.week.side)) } label: {
                RatioRow(item: item)
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("All tissues")
        .navigationBarTitleDisplayMode(.inline)
    }
}
