import RehabitCore
import SwiftUI
import UIKit

/// Pain for one set: dashed while not recorded (never shown as zero), filled
/// and coloured once given. Opens a small grid of half steps and the words.
struct PainChip: View {
    @Binding var pain: Double?
    @Binding var type: PainType?
    let context: String
    @State private var open = false

    var body: some View {
        Button {
            open = true
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "bolt.heart.fill")
                Text(pain.map { Format.number($0) } ?? "pain")
                if let type { Text(type.rawValue) }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(pain == nil ? Color.secondary : Format.painColor(pain))
            .background(pain == nil ? Color.clear : Format.painColor(pain).opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(pain == nil ? Color.secondary.opacity(0.6) : Format.painColor(pain),
                                            style: StrokeStyle(lineWidth: 1, dash: pain == nil ? [3, 2] : [])))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(context), pain")
        .accessibilityValue(pain.map { "\(Format.number($0)) out of 10" } ?? "not recorded")
        .popover(isPresented: $open) {
            PainPicker(pain: $pain, type: $type) { open = false }
                .presentationCompactAdaptation(.popover)
        }
    }
}
