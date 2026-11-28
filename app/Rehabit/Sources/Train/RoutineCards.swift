import RehabitCore
import SwiftUI

/// The routines as a row of cards, each with a Start button, ending in "New"
/// and "See all". The quickest way into a workout from Train.
struct RoutineCardsRow: View {
    @Environment(AppModel.self) private var model
    @Environment(LiveWorkoutCoordinator.self) private var live
    /// Opens the routine editor: a new routine, or one to change.
    let edit: (Routine) -> Void
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 176

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(model.routines) { routine in
                    RoutineCard(routine: routine, edit: { edit(routine) }, start: { live.start(routine: routine) })
                        .containerRelativeFrame(.horizontal) { width, _ in fitted(cardWidth, in: width) }
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                EndCard(title: "New", systemImage: "plus") {
                    edit(Routine(name: "", items: []))
                }
                .containerRelativeFrame(.horizontal) { width, _ in
                    fitted(model.routines.isEmpty ? cardWidth : cardWidth * 0.6, in: width)
                }
                .accessibilityLabel("New routine")
                .accessibilityIdentifier("routine-new")
                if !model.routines.isEmpty {
                    NavigationLink {
                        RoutinesView()
                    } label: {
                        EndCardLabel(title: "See all", systemImage: "list.bullet")
                    }
                    .buttonStyle(.plain)
                    .containerRelativeFrame(.horizontal) { width, _ in fitted(cardWidth * 0.6, in: width) }
                    .accessibilityLabel("All routines")
                    .accessibilityIdentifier("routine-see-all")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 16, for: .scrollContent)
    }

    /// At large text a card grows with it, but never past the screen less a peek
    /// of the next card, so its Start button is never cut off.
    private func fitted(_ wanted: CGFloat, in width: CGFloat) -> CGFloat {
        min(wanted, width - 32 - 24)
    }
}

/// A routine's name, how many exercises it has, when it was last done, and Start.
private struct RoutineCard: View {
    let routine: Routine
    let edit: () -> Void
    let start: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(routine.name.isEmpty ? "Routine" : routine.name)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(Format.count(routine.items.count, "exercise"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(RoutineFormat.lastDone(routine))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the routine to change it")
            Spacer(minLength: 0)
            Button(action: start) {
                Label("Start", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Start \(routine.name)")
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// The "New" card at the end of the row.
private struct EndCard: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { EndCardLabel(title: title, systemImage: systemImage) }
            .buttonStyle(.plain)
    }
}

private struct EndCardLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage).font(.title3.weight(.semibold))
            Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
        }
        .foregroundStyle(Color.accentColor)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        .contentShape(Rectangle())
    }
}
