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
                let today = model.today()
                LazyVStack(spacing: 16) {
                    WeekStrip()
                    if model.workouts.isEmpty && model.injuries.isEmpty && model.active == nil {
                        firstRun
                    } else {
                        if !today.workoutInProgress { upNext(today) }
                        checkIns(today)
                        ForEach(today.plans) { TodayPlanCard(glance: $0) }
                        WatchCard(lines: today.tissueLines, recovery: today.recovery, hasLoad: !today.tissues.isEmpty || !model.workouts.isEmpty)
                        attention(today)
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

    /// One primary action: the plan's rehab session when one is due, else the
    /// routine done longest ago, else an empty workout.
    private func upNext(_ today: TodaySummary) -> some View {
        let planned = today.plans.first { $0.routine != nil }
        let routine = planned?.routine ?? today.suggestion?.routine
        let reason = planned.flatMap { glance in glance.sessionsText.map { "\(glance.injury.label) · \($0)" } }
            ?? today.suggestion?.reason
        return DashboardCard(eyebrow: "Up next", title: routine?.name ?? "A new workout", systemImage: "dumbbell.fill") {
            if let reason { Text(reason).font(.subheadline).foregroundStyle(.secondary) }
            Button {
                if let routine { live.start(routine: routine) } else { live.startEmpty() }
            } label: {
                Text("Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("today-start")
            HStack {
                if routine != nil { Button("Empty workout") { live.startEmpty() } }
                Button("Log activity") { loggingActivity = true }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    @ViewBuilder private func checkIns(_ today: TodaySummary) -> some View {
        let due = today.due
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
        } else if let next = today.nextRound {
            Label("Next check-in: \(next.injuryLabels.joined(separator: ", ")), \(next.fireAt.formatted(.relative(presentation: .named)))",
                  systemImage: "waveform.path.ecg")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func attention(_ today: TodaySummary) -> some View {
        if sync.inbox != nil || today.overlaps > 0 || today.unreadable > 0 {
            DashboardCard(eyebrow: "Needs attention", systemImage: "exclamationmark.circle", tint: Palette.warning) {
                if let waiting = sync.inbox {
                    IncomingCard(records: waiting) { reviewingInbox = true }
                }
                if today.overlaps > 0 {
                    Button { reviewingOverlaps = true } label: {
                        Label(today.overlaps == 1 ? "A session was recorded twice" : "\(today.overlaps) sessions were recorded twice",
                              systemImage: "applewatch")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("overlap-card")
                }
                if today.unreadable > 0 {
                    Label("\(today.unreadable) records need a newer version of Rehabit", systemImage: "questionmark.folder")
                        .font(.subheadline).foregroundStyle(.secondary)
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

/// An injury's plan at a glance: its limits, the next milestone and the next visit.
struct TodayPlanCard: View {
    let glance: PlanGlance

    var body: some View {
        NavigationLink {
            InjuryDetailView(injuryID: glance.injury.id)
        } label: {
            DashboardCard(eyebrow: "Your plan · day \(glance.daysSinceOnset + 1)", title: glance.injury.label,
                          systemImage: "bandage.fill", tint: Palette.injury) {
                if !glance.limits.isEmpty {
                    WrapStack(spacing: 6) {
                        ForEach(glance.limits, id: \.self) { limit in
                            Text(limit)
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Palette.injury.opacity(0.14), in: Capsule())
                        }
                    }
                }
                if let next = glance.nextMilestone {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label(next.milestone.title.isEmpty ? next.sentence : next.milestone.title, systemImage: "flag")
                                .font(.subheadline).lineLimit(2)
                            Spacer(minLength: 8)
                            Text("\(glance.milestonesReached) of \(glance.milestones)").font(.footnote).foregroundStyle(.secondary)
                        }
                        if let fraction = next.fraction {
                            ProgressView(value: fraction).tint(Palette.injury)
                        }
                    }
                }
                if let text = glance.sessionsText, let routine = glance.routine {
                    Label("\(routine.name) · \(text)", systemImage: "repeat").font(.subheadline)
                }
                if let visit = glance.nextVisit, let days = glance.daysToVisit, days >= 0 {
                    Label(days == 0 ? "Visit today" : days == 1 ? "Visit tomorrow" : "Next visit \(visit.readable)",
                          systemImage: "calendar.badge.clock")
                        .font(.subheadline)
                        .foregroundStyle(days == 0 ? Palette.warning : .primary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("plan-card")
    }
}

// MARK: - Watch

/// Only what is outside its own usual: tissues (injured ones always) and
/// recovery readings. Describes; gives no verdict.
struct WatchCard: View {
    let lines: [TissueLine]
    let recovery: [RecoveryReading]
    let hasLoad: Bool

    var body: some View {
        if hasLoad || !recovery.isEmpty {
            DashboardCard(eyebrow: "Load and recovery", systemImage: "chart.bar.xaxis", accessory: { InfoButton(topic: .usualWeek) }) {
                if lines.isEmpty && recovery.isEmpty {
                    Text("Within your usual").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(lines.prefix(5)) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: line.isInjured ? "bandage.fill" : line.reading == .below ? "arrow.down.right" : "arrow.up.right")
                            .font(.caption)
                            .foregroundStyle(line.isInjured ? Palette.injury : Palette.load(line.reading == .below ? 0.5 : 1.6))
                            .accessibilityHidden(true)
                        Text(line.sentence).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(recovery) { reading in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "heart.text.square").font(.caption).foregroundStyle(Palette.warning).accessibilityHidden(true)
                        Text("\(reading.name): \(reading.recentMean > reading.usualHigh ? "above" : "below") its usual range")
                            .font(.subheadline)
                    }
                }
            }
            .accessibilityIdentifier("watch-card")
        }
    }
}
