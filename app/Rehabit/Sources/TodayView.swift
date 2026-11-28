import RehabitCore
import SwiftUI

/// The front door: what to do and what to know today. Only sections with
/// something to say are shown.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(LiveWorkoutCoordinator.self) private var live
    @State private var sync = MacSync.shared
    @State private var answering = false
    @State private var loggingActivity = false
    @State private var reviewingInbox = false
    @State private var reviewingOverlaps = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    WeekStrip()
                    if model.workouts.isEmpty && model.injuries.isEmpty && model.active == nil {
                        firstRun
                    } else {
                        if model.active == nil { upNext }
                        checkIns
                        ForEach(model.injuries.filter { $0.isActive && !($0.plan?.isEmpty ?? true) }) { injury in
                            PlanCard(injury: injury)
                        }
                        WatchCard()
                        attention
                        thisWeek
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Today")
            .navigationSubtitle(Date().formatted(.dateTime.weekday(.wide).month().day()))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton() } }
            .onAppear { sync.checkInbox(model) }
            .sheet(isPresented: $answering) {
                NavigationStack {
                    CheckInsList()
                        .navigationTitle("How does it feel?")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { answering = false } } }
                        .onChange(of: model.checkInRound.isEmpty) { _, empty in if empty { answering = false } }
                }
            }
            .sheet(isPresented: $loggingActivity) { LogActivitySheet() }
            .sheet(isPresented: $reviewingOverlaps) { OverlapReviewView() }
            .sheet(isPresented: $reviewingInbox) {
                if let waiting = sync.inbox {
                    IncomingRecordsView(records: waiting, onAdd: {
                        sync.takeInbox(model)
                        reviewingInbox = false
                    }, onLater: { reviewingInbox = false })
                }
            }
        }
    }

    // MARK: Sections

    private var firstRun: some View {
        DashboardCard(title: "Start your first workout", systemImage: "dumbbell.fill") {
            Text("Log sets as you go. Add an injury to track pain and a plan.")
                .font(.subheadline).foregroundStyle(.secondary)
            HStack {
                Button("Start") { live.startEmpty() }.buttonStyle(.borderedProminent)
                Button("Log activity") { loggingActivity = true }.buttonStyle(.bordered)
            }
        }
    }

    /// One primary action: the routine done longest ago, or an empty workout.
    private var upNext: some View {
        let next = model.routines.min { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        return DashboardCard(eyebrow: "Up next", title: next?.name ?? "A new workout", systemImage: "dumbbell.fill") {
            if let next {
                Text("\(Format.count(Set(next.items.map(\.exercise)).count, "exercise")) · \(next.lastUsed.map { "last done \($0.formatted(.relative(presentation: .named)))" } ?? "not done yet")")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button {
                if let next { live.start(routine: next) } else { live.startEmpty() }
            } label: {
                Text("Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("today-start")
            HStack {
                if next != nil { Button("Empty workout") { live.startEmpty() } }
                Button("Log activity") { loggingActivity = true }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder private var checkIns: some View {
        let due = model.checkInRound
        if !due.isEmpty {
            Button { answering = true } label: {
                DashboardCard(eyebrow: "Check in", title: due.count == 1 ? "How does \(due[0].injury.label) feel?"
                              : "\(due.count) pain questions are due", systemImage: "waveform.path.ecg", tint: Palette.injury) {
                    if due.count > 1 {
                        Text(due.map(\.injury.label).joined(separator: ", "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today-checkins")
        } else if let next = model.reminderRounds.min(by: { $0.fireAt < $1.fireAt }) {
            Label("Next check-in: \(next.injuryLabels.joined(separator: ", ")), \(next.fireAt.formatted(.relative(presentation: .named)))",
                  systemImage: "waveform.path.ecg")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var attention: some View {
        let overlaps = model.sessionOverlaps.count
        if sync.inbox != nil || overlaps > 0 {
            DashboardCard(eyebrow: "Needs attention", systemImage: "exclamationmark.circle", tint: Palette.warning) {
                if let waiting = sync.inbox {
                    IncomingCard(records: waiting) { reviewingInbox = true }
                }
                if overlaps > 0 {
                    Button { reviewingOverlaps = true } label: {
                        Label(overlaps == 1 ? "Your watch and Rehabit both recorded a visit"
                              : "Your watch and Rehabit both recorded \(overlaps) visits", systemImage: "applewatch")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("overlap-card")
                }
            }
        }
    }

    private var thisWeek: some View {
        let week = model.weekSummary()
        return DashboardCard(eyebrow: "This week") {
            StatRow(tiles: [("\(week.sessions)", week.sessions == 1 ? "session" : "sessions"),
                            ("\(week.workingSets)", "working sets")]
                    + (week.effortSessions * 2 >= max(1, week.sessions) && week.sessionLoad > 0
                       ? [(Format.number(week.sessionLoad.rounded()), "session load")] : []))
        }
    }
}

// MARK: - Week strip

/// Monday to Sunday of this week: a ring for a session, a dot for the day's
/// highest pain, a bolt for a flare-up.
struct WeekStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let today = Day(Date())
        var calendar = Calendar.current
        calendar.firstWeekday = Calendar.current.firstWeekday
        let weekday = calendar.component(.weekday, from: today.start())
        let first = today.adding(-((weekday - calendar.firstWeekday + 7) % 7))
        let days = model.calendar(from: first, to: first.adding(6))
        return HStack(spacing: 0) {
            ForEach(days) { day in
                DayDot(day: day, isToday: day.day == today, isFuture: day.day > today)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("week-strip")
    }
}

private struct DayDot: View {
    let day: CalendarDay
    let isToday: Bool
    let isFuture: Bool

    var body: some View {
        let letter = day.day.start().formatted(.dateTime.weekday(.narrow))
        VStack(spacing: 4) {
            Text(letter).font(.caption2.weight(.semibold)).foregroundStyle(isToday ? Color.accentColor : .secondary)
            ZStack {
                Circle()
                    .strokeBorder(day.workouts.isEmpty ? Color(.tertiarySystemFill) : Color.accentColor, lineWidth: 3)
                    .background(Circle().fill(day.workouts.isEmpty ? Color.clear : Color.accentColor.opacity(0.15)))
                Text("\(day.day.components.day)")
                    .font(.footnote.monospacedDigit().weight(isToday ? .bold : .regular))
                    .foregroundStyle(isFuture ? .tertiary : .primary)
            }
            .frame(width: 34, height: 34)
            HStack(spacing: 2) {
                if let pain = day.painHigh { Circle().fill(Palette.pain(pain)).frame(width: 6, height: 6) }
                if day.flares > 0 { Image(systemName: "bolt.fill").font(.system(size: 7)).foregroundStyle(Palette.warning) }
            }
            .frame(height: 7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        var parts = [day.day.start().formatted(.dateTime.weekday(.wide))]
        if !day.workouts.isEmpty { parts.append(Format.count(day.workouts.count, "session")) }
        if let pain = day.painHigh { parts.append("pain \(Format.number(pain))") }
        if day.flares > 0 { parts.append(day.flares == 1 ? "flare-up" : "\(day.flares) flare-ups") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Plan card

/// An injury's plan at a glance: its limits, the nearest milestone and the next visit.
struct PlanCard: View {
    @Environment(AppModel.self) private var model
    let injury: Injury

    var body: some View {
        let plan = injury.plan ?? InjuryPlan()
        let nextMilestone = model.milestones(for: injury).first { !$0.isReached }
        let day = Day(Date()).days(since: injury.onset) + 1
        NavigationLink {
            InjuryDetailView(injuryID: injury.id)
        } label: {
            DashboardCard(eyebrow: "Your plan · day \(day)", title: injury.label, systemImage: "bandage.fill", tint: Palette.injury) {
                if let rule = model.ruleText(for: injury) {
                    Label(rule, systemImage: "gauge.with.dots.needle.33percent")
                        .font(.subheadline)
                }
                if let milestone = nextMilestone {
                    Label(milestone.milestone.title.isEmpty ? milestone.sentence : milestone.milestone.title, systemImage: "flag")
                        .font(.subheadline)
                }
                if let visit = plan.nextVisit {
                    Label(visit == Day(Date()) ? "Visit today" : "Next visit \(visit.readable)", systemImage: "calendar.badge.clock")
                        .font(.subheadline)
                        .foregroundStyle(visit == Day(Date()) ? Palette.warning : .primary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("plan-card")
    }
}

// MARK: - Watch

/// Only what is outside usual: tissues loaded well above or below their usual
/// week (injured ones first), and recovery readings outside their usual range.
struct WatchCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let injured = Set(model.injuries.filter(\.isActive).flatMap { injury in
            injury.tissues.flatMap { tissue in injury.side.bodySides.map { tissue + "|" + $0.rawValue } }
        })
        let weeks = model.tissueWeeks()
        let flagged = weeks.filter { week in
            guard let ratio = week.ratio else { return false }
            return ratio >= 1.5 || (injured.contains(week.id) && ratio >= 1.2)
        }
        .sorted { (injured.contains($0.id) ? 1 : 0, $0.ratio ?? 0) > (injured.contains($1.id) ? 1 : 0, $1.ratio ?? 0) }
        let recovery = model.recoveryReadings().filter(\.isOutsideUsual)
        if !weeks.isEmpty || !recovery.isEmpty {
            DashboardCard(eyebrow: "Load and recovery", systemImage: "chart.bar.xaxis") {
                if flagged.isEmpty && recovery.isEmpty {
                    Text("Within your usual").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(flagged.prefix(4)) { week in
                    HStack(spacing: 10) {
                        if injured.contains(week.id) {
                            Image(systemName: "bandage.fill").foregroundStyle(Palette.injury).font(.caption)
                        }
                        Text(week.side == .both ? week.tissue.name : "\(Format.side(week.side)) \(week.tissue.name.lowercased())")
                            .font(.subheadline).lineLimit(1)
                        Spacer(minLength: 8)
                        RatioBar(ratio: week.ratio)
                        Text(String(format: "%.1f×", week.ratio ?? 0)).font(.subheadline.monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(recovery) { reading in
                    HStack {
                        Image(systemName: "heart.text.square").foregroundStyle(Palette.warning).font(.caption)
                        Text(reading.name).font(.subheadline)
                        Spacer()
                        Text(reading.recentMean > reading.usualHigh ? "above usual" : "below usual")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityIdentifier("watch-card")
        }
    }
}
