import RehabitCore
import SwiftUI

/// The history as a month, inside Train: which days had sessions, the highest
/// pain answered each day, and flare-ups. Swipe or use the arrows to change
/// month. Today is chosen to begin with, and the chosen day's sessions and pain
/// show under the grid. Days still to come cannot be chosen.
struct MonthSections: View {
    @Environment(AppModel.self) private var model
    let tallies: [String: WorkoutTally]
    /// Months back from this one: 0 is this month. Kept as an offset, not a fixed
    /// year and month, so the view follows the date after midnight.
    @State private var monthsBack = 0
    @State private var selected: Day?

    var body: some View {
        let today = Day(Date())
        let (year, month) = Self.month(monthsBack, from: today)
        let days = model.calendar(year: year, month: month)
        // Today is chosen until another day is; in another month, nothing is.
        let chosen = selected ?? (monthsBack == 0 ? today : nil)
        let chosenDay = days.first { $0.day == chosen }
        Section {
            header(year: year, month: month)
                .listRowSeparator(.hidden)
            MonthGrid(days: days, today: today, selected: chosen) { selected = $0 }
                .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 8, trailing: 8))
                .contentShape(Rectangle())
                .gesture(swipe)
                .accessibilityIdentifier("calendar-grid")
            MonthSummary(days: days)
        }
        if let chosenDay {
            DaySection(day: chosenDay, tallies: tallies, isToday: chosenDay.day == today)
        }
    }

    /// Left for the next month, right for the one before.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > 50, abs(dx) > abs(dy) * 1.5 else { return }
                step(dx < 0 ? 1 : -1)
            }
    }

    /// The year and month `back` months before today's.
    static func month(_ back: Int, from today: Day) -> (Int, Int) {
        let c = today.components
        let index = c.year * 12 + (c.month - 1) - back
        return (index / 12, index % 12 + 1)
    }

    private func header(year: Int, month: Int) -> some View {
        HStack {
            Button { step(-1) } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Previous month")
            Spacer()
            HStack(spacing: 6) {
                Text(Day(year: year, month: month, day: 1).readableMonth)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("calendar-month")
                CalendarLegendButton()
            }
            Spacer()
            Button { step(1) } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Next month")
            .disabled(monthsBack == 0)
        }
        .buttonStyle(.borderless)
    }

    private func step(_ by: Int) {
        let next = monthsBack - by
        guard next >= 0 else { return }
        withAnimation(.snappy) { monthsBack = next }
        selected = nil
    }
}

/// An (i) beside the month that shows what the marks on a day mean.
private struct CalendarLegendButton: View {
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(systemName: "info.circle").imageScale(.medium)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("What the marks mean")
        .accessibilityIdentifier("calendar-legend")
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(Color.accentColor).frame(width: 8, height: 8).frame(width: 24)
                    Text("A session")
                }
                HStack(spacing: 8) {
                    Text("3").font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 4)
                        .background(Palette.pain(3).opacity(0.25), in: Capsule())
                        .frame(width: 24)
                    Text("Highest pain answered")
                }
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill").foregroundStyle(.orange).frame(width: 24)
                    Text("A flare-up")
                }
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.25)).frame(width: 20, height: 16)
                        .frame(width: 24)
                    Text("Shaded by how hard the session was")
                }
            }
            .font(.subheadline)
            .padding(16)
            .fixedSize(horizontal: false, vertical: true)
            .frame(idealWidth: 280)
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// "4 sessions · highest pain 3 · 1 flare-up" for the month shown.
private struct MonthSummary: View {
    let days: [CalendarDay]

    var body: some View {
        let sessions = days.reduce(0) { $0 + $1.workouts.count }
        let active = days.filter { !$0.workouts.isEmpty }.count
        let flares = days.reduce(0) { $0 + $1.flares }
        let pain = days.compactMap(\.painHigh).max()
        var parts = [Format.count(sessions, "session")]
        if sessions > 0 { parts.append("on \(Format.count(active, "day"))") }
        if let pain { parts.append("highest pain \(Format.number(pain))") }
        if flares > 0 { parts.append(Format.count(flares, "flare-up")) }
        return Text(parts.joined(separator: " · "))
            .font(.subheadline)
            .accessibilityIdentifier("calendar-summary")
    }
}

/// The days of a month in weeks, starting on the locale's first weekday.
private struct MonthGrid: View {
    let days: [CalendarDay]
    let today: Day
    let selected: Day?
    let choose: (Day) -> Void

    private var calendar: Foundation.Calendar { .current }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let full = calendar.standaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        let order = (0..<7).map { (first + $0) % 7 }
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(order.map { $0 + 100 }, id: \.self) { key in
                let index = key - 100
                Text(symbols[index])
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(full[index])
            }
            ForEach((0..<leadingBlanks).map { "blank-\($0)" }, id: \.self) { _ in
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
            ForEach(days) { day in
                DayCell(day: day, isSelected: selected == day.day, isToday: day.day == today,
                        isFuture: day.day > today) {
                    choose(day.day)
                }
            }
        }
        // The grid keeps seven columns; past this size the numbers no longer fit.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var leadingBlanks: Int {
        guard let first = days.first else { return 0 }
        let weekday = calendar.component(.weekday, from: first.day.start())
        return (weekday - calendar.firstWeekday + 7) % 7
    }
}

private struct DayCell: View {
    let day: CalendarDay
    let isSelected: Bool
    let isToday: Bool
    let isFuture: Bool
    let tap: () -> Void
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 58
    @ScaledMetric(relativeTo: .callout) private var circle: CGFloat = 30

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 2) {
                Text("\(day.day.components.day)")
                    .font(.callout.monospacedDigit().weight(isToday ? .bold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: circle, height: circle)
                    .background {
                        if isSelected {
                            Circle().fill(Color.accentColor)
                        } else if isToday {
                            Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                HStack(spacing: 3) {
                    if !day.workouts.isEmpty {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                    }
                    if let pain = day.painHigh {
                        Text(Format.number(pain))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 3)
                            .background(Format.painColor(pain).opacity(0.25), in: Capsule())
                    }
                    if day.flares > 0 {
                        HStack(spacing: 0) {
                            Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(.orange)
                            if let flare = day.flareHigh, flare > (day.painHigh ?? -1) {
                                Text(Format.number(flare))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.orange)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                }
                .frame(minHeight: 14)
            }
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                // Tinted by the day's hardest session: stronger for a harder one.
                if let effort = day.effort {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.06 + min(max(effort, 0), 10) / 10 * 0.24))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Days still to come have nothing to show yet.
        .opacity(isFuture ? 0.35 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("calendar-day-\(day.day.description)")
        .disabled(isFuture)
    }

    /// "Nov 12: 1 session, pain 3, flare-up".
    private var label: String {
        var parts: [String] = []
        if !day.workouts.isEmpty { parts.append(Format.count(day.workouts.count, "session")) }
        if let effort = day.effort { parts.append("effort \(Format.number(effort))") }
        if let pain = day.painHigh { parts.append("pain \(Format.number(pain))") }
        let worst = day.flareHigh.map { " up to \(Format.number($0))" } ?? ""
        if day.flares == 1 { parts.append("flare-up\(worst)") } else if day.flares > 1 { parts.append("\(day.flares) flare-ups\(worst)") }
        if parts.isEmpty { parts.append("nothing logged") }
        let date = day.day.start().formatted(.dateTime.month(.abbreviated).day())
        return "\(date)\(isToday ? ", today" : ""): " + parts.joined(separator: ", ")
    }
}

/// What was logged on one day: its sessions, to open, and its pain.
private struct DaySection: View {
    @Environment(AppModel.self) private var model
    let day: CalendarDay
    let tallies: [String: WorkoutTally]
    let isToday: Bool

    var body: some View {
        Section {
            if day.isEmpty {
                Text("Nothing logged").foregroundStyle(.secondary)
            }
            ForEach(day.workouts) { workout in
                NavigationLink {
                    WorkoutDetailView(workout: workout)
                } label: {
                    WorkoutRow(workout: workout, tally: tallies[workout.id], unit: model.profile.unit, showsWeekday: false)
                }
            }
            if let pain = day.painHigh {
                LabeledContent("Highest pain answered", value: Format.number(pain))
            }
            if let pain = day.setPain {
                LabeledContent("Highest pain on a set", value: Format.number(pain))
            }
            if day.flares > 0 {
                Label {
                    Text((day.flares == 1 ? "1 flare-up logged" : "\(day.flares) flare-ups logged")
                         + (day.flareHigh.map { ", worst \(Format.number($0))" } ?? ""))
                } icon: {
                    Image(systemName: "bolt.fill").foregroundStyle(.orange)
                }
            }
        } header: {
            Text(isToday ? "Today" : day.day.readable)
        }
    }
}
