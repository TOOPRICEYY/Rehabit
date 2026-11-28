import RehabitCore
import SwiftUI

/// A chip that sits in a `ChipGrid` after the values and does something
/// instead of choosing one: "Same as last (2)".
struct ChipAction {
    let title: String
    var accessibilityLabel: String? = nil
    var accessibilityIdentifier: String? = nil
    let action: () -> Void
}

/// One grid of chips for picking at most one value: pain 0 to 10 in half
/// points, effort 0 to 10, or a pain word. Nothing is chosen until a chip is
/// tapped, so an untouched grid is never read as zero; tapping the chosen chip
/// clears it. Every value is on screen at once, in rows whose count follows
/// the text size, and an extra action chip can sit inside the grid.
struct ChipGrid<Value: Hashable>: View {
    @Binding var selection: Value?
    let values: [Value]
    let text: (Value) -> String
    let spokenLabel: (Value) -> String
    /// The chip's colour. Nil for a neutral chip that turns the accent colour when chosen.
    var tint: ((Value) -> Color)? = nil
    /// Columns at standard sizes, large accessibility sizes and the largest ones.
    var columns: (regular: Int, large: Int, largest: Int) = (7, 4, 3)
    var minHeight: CGFloat = 44
    var font: Font = .callout
    var extra: ChipAction? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    private var columnCount: Int {
        typeSize >= .accessibility3 ? columns.largest : typeSize.isAccessibilitySize ? columns.large : columns.regular
    }

    var body: some View {
        let count = max(1, columnCount)
        let rows = stride(from: 0, to: values.count, by: count).map { Array(values[$0..<min($0 + count, values.count)]) }
        let lastFree = count - (rows.last?.count ?? count)
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(rows.indices, id: \.self) { index in
                GridRow {
                    ForEach(rows[index], id: \.self) { chip($0) }
                    if index == rows.count - 1, let extra, lastFree >= min(3, count) {
                        // Room left in the last row: the action fills it.
                        action(extra).gridCellColumns(lastFree)
                    } else if index == rows.count - 1, lastFree > 0 {
                        ForEach(0..<lastFree, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
            if let extra, lastFree < min(3, count) {
                GridRow { action(extra).gridCellColumns(count) }
            }
        }
        .padding(.vertical, 4)
    }

    private func chip(_ value: Value) -> some View {
        let chosen = selection == value
        let color = tint?(value) ?? Color.accentColor
        return Button {
            selection = chosen ? nil : value
        } label: {
            Text(text(value))
                .font(font.monospacedDigit().weight(chosen ? .bold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .padding(.horizontal, 2)
                .background(fill(color, chosen: chosen), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    if chosen {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary, lineWidth: 2)
                    }
                }
                // Black on a solid pain colour is legible in both modes; white on green or yellow is not.
                .foregroundStyle(chosen && tint != nil ? Color.black : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spokenLabel(value))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func fill(_ color: Color, chosen: Bool) -> Color {
        if chosen { return tint == nil ? color.opacity(scheme == .dark ? 0.45 : 0.3) : color }
        if tint == nil { return Color(.tertiarySystemFill) }
        return color.opacity(scheme == .dark ? 0.28 : 0.18)
    }

    private func action(_ extra: ChipAction) -> some View {
        Button(action: extra.action) {
            Text(extra.title)
                .font(font.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: minHeight)
                .padding(.horizontal, 6)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5))
                .foregroundStyle(Color.accentColor)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(extra.accessibilityLabel ?? extra.title)
        .accessibilityIdentifier(extra.accessibilityIdentifier ?? "")
    }
}

extension ChipGrid where Value == Double {
    /// Pain 0 to 10 in half points, in the pain colours.
    static func pain(_ selection: Binding<Double?>, extra: ChipAction? = nil) -> ChipGrid {
        ChipGrid(selection: selection, values: Format.painSteps, text: { Format.number($0) },
                 spokenLabel: { "Pain \(Format.number($0))" }, tint: { Palette.pain($0) }, extra: extra)
    }

    /// Effort 0 to 10 in whole numbers, in one neutral colour.
    static func effort(_ selection: Binding<Double?>) -> ChipGrid {
        ChipGrid(selection: selection, values: (0...10).map(Double.init), text: { Format.number($0) },
                 spokenLabel: { "Effort \(Format.number($0))" }, columns: (6, 4, 3), font: .body)
    }
}

extension ChipGrid where Value == PainType {
    /// The words for how pain feels.
    static func painType(_ selection: Binding<PainType?>) -> ChipGrid {
        ChipGrid(selection: selection, values: PainType.allCases, text: { $0.rawValue }, spokenLabel: { $0.rawValue },
                 columns: (4, 2, 2), minHeight: 36, font: .footnote)
    }
}

/// Pain 0 to 10 in half points. Kept for the screens that still use the old name.
struct PainChipStrip: View {
    @Binding var value: Double?
    var body: some View { ChipGrid.pain($value) }
}

/// The pain words as chips. Kept for the screens that still use the old name.
struct PainTypeChips: View {
    @Binding var selection: PainType?
    var body: some View { ChipGrid.painType($selection) }
}
