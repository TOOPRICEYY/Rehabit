import RehabitCore
import SwiftUI
import UIKit

/// Pain on a set in two taps: open the chip, tap a number. How it feels is
/// chosen first if wanted, since tapping a number closes the picker.
struct PainPicker: View {
    @Binding var pain: Double?
    @Binding var type: PainType?
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Pain").font(.headline)
                Spacer()
                Button("Not recorded") { pain = nil; type = nil; done() }.font(.footnote)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(PainType.allCases, id: \.self) { word in
                    let chosen = type == word
                    Button {
                        type = chosen ? nil : word
                    } label: {
                        Text(word.rawValue)
                            .font(.footnote)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(chosen ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                            .foregroundStyle(chosen ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Feels \(word.rawValue)")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(Format.painSteps, id: \.self) { step in
                    let chosen = pain == step
                    Button {
                        pain = step
                        done()
                    } label: {
                        Text(Format.number(step))
                            .font(.callout.monospacedDigit().weight(chosen ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(chosen ? Format.painColor(step) : Format.painColor(step).opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(chosen ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Format.number(step))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .padding(16)
        .frame(width: 330)
    }
}
