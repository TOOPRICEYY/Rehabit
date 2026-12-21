import RehabitCore
import SwiftUI

/// The Rehab tab's old name, kept so RootView needs no change.
typealias InjuriesView = RehabView

/// The Rehab tab: the pain questions due now, Log pain and Record uninjured
/// body part, each active injury as a card, body parts with pain and no
/// injury, and resolved injuries folded away.
struct RehabView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var logging = false
    @State private var pickingBodyPart = false
    @State private var picked: BodyPartChoice?
    @State private var loggingBodyPart: BodyPartChoice?
    @State private var showResolved = false

    var body: some View {
        let active = model.injuries.filter(\.isActive)
        let resolved = model.injuries.filter { !$0.isActive }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.injuries.isEmpty && model.bodyPartPain.isEmpty {
                        ContentUnavailableView {
                            Label("No injuries", systemImage: "bandage")
                        } actions: {
                            Button("Add injury") { adding = true }.buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 40)
                    }
                    CheckInCards()
                    if !active.isEmpty {
                        Button { logging = true } label: {
                            Label("Log pain", systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Palette.injury)
                        .controlSize(.large)
                    }
                    Button { pickingBodyPart = true } label: {
                        Label("Record uninjured body part", systemImage: "figure.stand").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Palette.injury)
                    .controlSize(.large)
                    .accessibilityIdentifier("rehab-record-body-part")
                    ForEach(active) { injury in
                        NavigationLink { InjuryDetailView(injuryID: injury.id) } label: { InjuryCard(injury: injury) }
                            .buttonStyle(.plain)
                    }
                    BodyPartsCard()
                    if !resolved.isEmpty {
                        DashboardCard {
                            DisclosureGroup("Resolved (\(resolved.count))", isExpanded: $showResolved) {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(resolved) { injury in
                                        NavigationLink { InjuryDetailView(injuryID: injury.id) } label: {
                                            HStack {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(injury.label).foregroundStyle(.primary)
                                                    Text("Resolved \(injury.resolvedOn?.readable ?? "")")
                                                        .font(.footnote).foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                                            }
                                            .padding(.vertical, 8)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    }
                    if active.count > 1 {
                        NavigationLink { AllSitesView() } label: {
                            DashboardCard {
                                HStack {
                                    Label("Pain and load, every site", systemImage: "chart.xyaxis.line")
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("all-sites-link")
                    }
                }
                .padding(16)
                .animation(.default, value: model.checkInRound.map(\.id))
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Rehab")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { SettingsButton() }
                if !active.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { ShareReportMenu(injury: nil) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { adding = true } label: { Label("Add injury", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $adding) { InjuryEditorView(injury: nil) }
            .sheet(isPresented: $logging) { LogPainSheet() }
            // The picker first, then the pain sheet for what was picked, once the picker has gone.
            .sheet(isPresented: $pickingBodyPart, onDismiss: {
                loggingBodyPart = picked
                picked = nil
            }) {
                BodyPartPicker { picked = $0 }
            }
            .sheet(item: $loggingBodyPart) { LogPainSheet(bodyPart: $0) }
        }
    }
}

/// An active injury at a glance: side, day since it began, the last pain and
/// how the latest sessions sat against the limits.
struct InjuryCard: View {
    @Environment(AppModel.self) private var model
    let injury: Injury

    var body: some View {
        let last = model.painHistory(for: injury).filter { $0.pain != nil }
            .max { ($0.answeredAt ?? $0.dueAt) < ($1.answeredAt ?? $1.dueAt) }
        let status = CoreStandIn.limitStatus(model.ruleChecks(for: injury), hasRule: injury.plan?.rule != nil)
        DashboardCard(title: injury.label, systemImage: "bandage", tint: Palette.injury) {
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        } content: {
            WrapStack(spacing: 8) {
                SideChip(side: injury.side)
                Text("Day \(injury.dayNumber())").font(.subheadline.monospacedDigit())
                if let last, let pain = last.pain {
                    HStack(spacing: 4) {
                        Circle().fill(Palette.pain(pain)).frame(width: 8, height: 8)
                        Text("Pain \(Format.number(pain)) · \((last.answeredAt ?? last.dueAt).formatted(.relative(presentation: .named)))")
                    }
                    .font(.subheadline)
                }
            }
            if let status {
                LimitStatusLine(text: status.text, outcome: status.outcome)
            } else {
                Text("No plan yet").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(injury.label), \(injury.sideText), day \(injury.dayNumber())\(last?.pain.map { ", last pain \(Format.number($0))" } ?? ""). \(status?.text ?? "No plan yet")")
    }
}

/// "Left", "Right" or "Both" in a small purple capsule.
struct SideChip: View {
    let side: Side

    var body: some View {
        Text(side == .both ? "Both sides" : Format.side(side))
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Palette.injury.opacity(0.15), in: Capsule())
    }
}

/// An outcome mark and a line about it.
struct LimitStatusLine: View {
    let text: String
    let outcome: RuleOutcome

    var body: some View {
        HStack(spacing: 6) {
            OutcomeMark(outcome: outcome, size: 22)
            Text(text).font(.subheadline)
        }
    }
}

/// The report to share: one injury, or every active one in a single document.
/// With an injury, the menu also opens the report to read first.
struct ShareReportMenu: View {
    @Environment(AppModel.self) private var model
    let injury: Injury?
    var onPreview: (() -> Void)? = nil

    var body: some View {
        let active = model.injuries.filter(\.isActive)
        Menu {
            if let injury {
                ReportShareLink(title: "Rehabit report: \(injury.label)", label: "This injury") {
                    model.reportText(for: injury)
                }
            } else {
                ForEach(active) { one in
                    ReportShareLink(title: "Rehabit report: \(one.label)", label: one.label) { model.reportText(for: one) }
                }
            }
            if active.count > 1 {
                ReportShareLink(title: "Rehabit report: all injuries", label: "All active (\(active.count))",
                                systemImage: "doc.on.doc") {
                    model.reportText(for: model.injuries.filter(\.isActive))
                }
            }
            if let onPreview {
                Button(action: onPreview) { Label("Preview report", systemImage: "eye") }
            }
        } label: {
            Label("Share report", systemImage: "square.and.arrow.up")
        }
    }
}
