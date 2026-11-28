import RehabitCore
import SwiftUI
import UIKit

extension ActiveWorkoutView {
    /// Always in reach: the rest countdown after a set marked done (or the
    /// time since the last set) and the way to add the next exercise.
    var bottomBar: some View {
        VStack(spacing: 6) {
        if let run = model.holdRun {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                HStack {
                    Label("Holding \(run.exercise): \(Format.elapsed(run.elapsed(at: context.date)))", systemImage: "stopwatch")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                    Spacer()
                    Button("Cancel") { model.cancelHold() }.controlSize(.small)
                        .accessibilityHint("Stops timing and saves nothing")
                    Button("Stop") { model.stopHold() }.buttonStyle(.borderedProminent).controlSize(.small)
                }
                .padding(.horizontal, 20).padding(.top, 8)
            }
        }
        if let nextSet = model.nextUp {
            let next = nextSet.exercise
            let side = nextSet.side == .both ? "" : ", \(Format.side(nextSet.side).lowercased())"
            // Tapping it brings that exercise into view.
            Button { scrollTo = next } label: {
                Label("Next: \(next)\(side)", systemImage: "arrow.turn.down.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityHint("Scrolls to \(next)")
                .padding(.horizontal, 20)
                .padding(.top, 8)
        }
        HStack(spacing: 12) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let rest = model.rest, context.date.timeIntervalSince(rest.endsAt) < 30 {
                    RestReadout(rest: rest, now: context.date)
                } else {
                    let since = model.lastActivity.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
                    // Before the first set is done the clock counts from the start.
                    let started = model.activeSets.contains(where: \.isDone)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(started ? "Since last set" : "Since start").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        Text(Format.elapsed(since)).font(.title3.monospacedDigit().weight(.semibold))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 8)
            Button {
                dismissKeyboard()
                picker = .add
            } label: {
                if model.rest == nil {
                    Label("Add exercise", systemImage: "plus")
                        .font(.headline)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                } else {
                    Image(systemName: "plus").font(.headline).accessibilityLabel("Add exercise")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        }
        .background(.bar)
        // A bar that grew with the largest text sizes would cover half the screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
