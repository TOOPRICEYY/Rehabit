import RehabitCore
import SwiftUI

/// One finished session in a list: a lift or activity icon, the title and the
/// time, a "6 ex · 24 sets" line (or the activity's line), and a small effort ring.
/// Used by the history list and by a day of the month view.
struct WorkoutRow: View {
    @Environment(AppModel.self) private var model
    let workout: Workout
    /// From `workoutTallies()`, worked out once for the whole list.
    let tally: WorkoutTally?
    let unit: WeightUnit
    /// The weekday with the time, in the week list; the time alone under a chosen day.
    var showsWeekday = true
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .resizable()
                .scaledToFit()
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                // The icon stops growing at large text, so the words keep the width.
                .frame(width: min(iconWidth, 30), height: min(iconWidth, 30))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(workout.title).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(time).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.title)
                        Text(time).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text(meta)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let effort = workout.effort {
                EffortRing(effort: effort)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var icon: String {
        workout.activity.map { Format.activityIcon($0.type) } ?? "dumbbell"
    }

    private var time: String {
        showsWeekday
            ? workout.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            : workout.start.formatted(date: .omitted, time: .shortened)
    }

    /// "6 ex · 24 sets", or "Running · 5.01 km · 31 min".
    private var meta: String {
        if let activity = workout.activity {
            var line = Format.activityLine(activity, minutes: workout.minutes, unit: unit)
            if let counted = countedAs { line += " · " + counted }
            return line
        }
        let tally = tally ?? WorkoutTally()
        var parts = ["\(tally.exercises) ex", Format.count(tally.sets, "set")]
        if let minutes = workout.minutes, minutes >= 1 { parts.append(Format.duration(minutes: minutes)) }
        return parts.joined(separator: " · ")
    }

    /// "counts as Cycling" when the person chose a kind, "not counted" when it adds no load.
    /// Worked out only for an activity's row, and only when the row is shown.
    private var countedAs: String? {
        guard let activity = workout.activity else { return nil }
        if activity.countsAs == AppModel.notCounted { return "not counted" }
        if let load = model.activityLoad(for: workout), load.effectiveReps == 0 { return "not counted" }
        if let kind = activity.countsAs, let name = model.activityKinds.first(where: { $0.id == kind })?.name {
            return "counts as \(name)"
        }
        return nil
    }

    private var label: String {
        var spoken = "\(workout.title), \(time), "
        if workout.activity == nil, let tally {
            spoken += "\(Format.count(tally.exercises, "exercise")), \(Format.count(tally.sets, "set"))"
            if let minutes = workout.minutes, minutes >= 1 { spoken += ", \(Format.duration(minutes: minutes))" }
        } else {
            spoken += meta
        }
        if let effort = workout.effort { spoken += ", effort \(Format.number(effort)) of 10" }
        return spoken
    }
}

/// How hard a session was, as a small ring filled to effort out of 10.
struct EffortRing: View {
    let effort: Double
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().stroke(Color(.tertiarySystemFill), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(effort / 10, 0), 1))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(Format.number(effort))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .padding(3)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
