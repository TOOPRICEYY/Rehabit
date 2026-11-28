import RehabitCore
import SwiftUI

/// Finished sessions in calendar weeks (the locale's first weekday), newest first.
struct TrainWeek: Identifiable {
    let start: Day
    let workouts: [Workout]
    var id: Day { start }
    var end: Day { start.adding(6) }

    /// `workouts` must be newest first, as the model keeps them.
    static func group(_ workouts: [Workout], calendar: Foundation.Calendar = .current) -> [TrainWeek] {
        var weeks: [TrainWeek] = []
        for workout in workouts {
            let start = weekStart(of: workout.startDay, calendar: calendar)
            if let last = weeks.last, last.start == start {
                weeks[weeks.count - 1] = TrainWeek(start: start, workouts: last.workouts + [workout])
            } else {
                weeks.append(TrainWeek(start: start, workouts: [workout]))
            }
        }
        return weeks
    }

    static func weekStart(of day: Day, calendar: Foundation.Calendar = .current) -> Day {
        let weekday = calendar.component(.weekday, from: day.start())
        return day.adding(-((weekday - calendar.firstWeekday + 7) % 7))
    }
}

/// The history list: a section per week, this week's with its numbers on top.
struct HistorySections: View {
    @Environment(AppModel.self) private var model
    let tallies: [String: WorkoutTally]
    let repeatWorkout: (Workout) -> Void
    let delete: (Workout) -> Void

    var body: some View {
        let thisWeek = TrainWeek.weekStart(of: Day(Date()))
        let weeks = TrainWeek.group(model.workouts)
        let unit = model.profile.unit
        if model.workouts.isEmpty {
            Section {
                ContentUnavailableView("No sessions yet", systemImage: "dumbbell",
                                       description: Text("Finished workouts and activities show here."))
            }
        } else {
            // This week shows its numbers even before its first session.
            if weeks.first?.start != thisWeek {
                Section {
                    WeekStats(start: thisWeek)
                } header: {
                    Text("This week")
                }
            }
            ForEach(weeks) { week in
                Section {
                    if week.start == thisWeek { WeekStats(start: thisWeek) }
                    ForEach(week.workouts) { workout in
                        row(workout, unit: unit)
                    }
                } header: {
                    header(week, thisWeek: thisWeek)
                }
            }
        }
    }

    private func row(_ workout: Workout, unit: WeightUnit) -> some View {
        NavigationLink {
            WorkoutDetailView(workout: workout)
        } label: {
            WorkoutRow(workout: workout, tally: tallies[workout.id], unit: unit)
        }
        .swipeActions(edge: .leading) {
            // A session with no sets (an activity, or one emptied) has nothing to repeat.
            if canRepeat(workout) {
                Button("Repeat", systemImage: "arrow.clockwise") { repeatWorkout(workout) }
                    .tint(.accentColor)
            }
        }
        .swipeActions(edge: .trailing) {
            // Not the destructive role: that removes the row before the person confirms.
            Button("Delete", systemImage: "trash") { delete(workout) }
                .tint(.red)
        }
        .contextMenu {
            if canRepeat(workout) {
                Button("Repeat this workout", systemImage: "arrow.clockwise") { repeatWorkout(workout) }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { delete(workout) }
        }
    }

    private func canRepeat(_ workout: Workout) -> Bool {
        workout.activity == nil && (tallies[workout.id]?.sets ?? 0) > 0
    }

    /// "This week", "Last week" or "Nov 10 – 16", then "3 sessions · 30 sets".
    private func header(_ week: TrainWeek, thisWeek: Day) -> some View {
        let name: String
        if week.start == thisWeek { name = "This week" }
        else if week.start == thisWeek.adding(-7) { name = "Last week" }
        else {
            let from = week.start.start(), to = week.end.start()
            name = (from..<to.addingTimeInterval(1)).formatted(.interval.month(.abbreviated).day())
        }
        // This week's numbers are in its tiles already.
        if week.start == thisWeek { return Text(name) }
        let sets = week.workouts.reduce(0) { $0 + (tallies[$1.id]?.sets ?? 0) }
        var parts = [name, Format.count(week.workouts.count, "session")]
        if sets > 0 { parts.append(Format.count(sets, "set")) }
        return Text(parts.joined(separator: " · "))
    }
}

/// This week's numbers: sessions, working sets, volume, and the session load
/// once at least half the sessions were given an effort.
struct WeekStats: View {
    @Environment(AppModel.self) private var model
    let start: Day

    var body: some View {
        let week = model.weekSummary(from: start, to: start.adding(6))
        let unit = model.profile.unit
        let showsLoad = week.effortSessions > 0 && week.effortSessions * 2 >= week.sessions
        // Side by side only when every number and word fits whole; then two by
        // two; then one under another. Never cut short ("14,5…").
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                tiles(week, unit: unit, load: showsLoad).fixedSize()
            }
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow { sessions(week); sets(week) }
                GridRow { volume(week, unit: unit); if showsLoad { load(week) } }
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 10) { tiles(week, unit: unit, load: showsLoad) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("train-week-stats")
    }

    @ViewBuilder
    private func tiles(_ week: WeekSummary, unit: WeightUnit, load showsLoad: Bool) -> some View {
        sessions(week)
        sets(week)
        volume(week, unit: unit)
        if showsLoad { load(week) }
    }

    private func sessions(_ week: WeekSummary) -> some View {
        WeekTile(value: "\(week.sessions)", label: week.sessions == 1 ? "session" : "sessions")
    }
    private func sets(_ week: WeekSummary) -> some View {
        WeekTile(value: "\(week.workingSets)", label: "working sets")
    }
    private func volume(_ week: WeekSummary, unit: WeightUnit) -> some View {
        WeekTile(value: Format.weight(week.volumeKg, unit, decimals: false), label: "volume")
    }
    private func load(_ week: WeekSummary) -> some View {
        HStack(alignment: .top, spacing: 2) {
            WeekTile(value: Int(week.sessionLoad.rounded()).formatted(), label: "session load")
            InfoButton(topic: .sessionLoad)
        }
    }
}

/// A number and what it counts, never shortened: it wraps or the row stacks instead.
private struct WeekTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .fontDesign(.rounded)
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
