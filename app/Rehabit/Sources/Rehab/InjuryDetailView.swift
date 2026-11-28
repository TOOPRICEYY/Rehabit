import RehabitCore
import SwiftUI

/// One injury's page, top to bottom: the header with Log pain, the questions
/// due for it, the pain trend since it began, the plan, sessions against the
/// limits, milestones, then load and symmetry and the details folded away.
struct InjuryDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let injuryID: String
    @State private var editing = false
    @State private var logging = false
    @State private var planning = false
    @State private var previewing = false
    @State private var showLoad = false
    @State private var showDetails = false

    var body: some View {
        if let injury = model.injuries.first(where: { $0.id == injuryID }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    InjuryHeaderCard(injury: injury) { logging = true }
                    CheckInCards(injuryID: injury.id)
                    DashboardCard(title: "Pain", systemImage: "waveform.path.ecg", tint: Palette.injury) {
                        PainTrendChart(injury: injury) { logging = true }
                    }
                    PlanCard(injury: injury) { planning = true }
                    if injury.plan?.rule != nil { SessionsAgainstLimitsCard(injury: injury) }
                    if !(injury.plan?.milestones.isEmpty ?? true) { MilestonesCard(injury: injury) }
                    DashboardCard {
                        DisclosureGroup("Load and symmetry", isExpanded: $showLoad) {
                            VStack(alignment: .leading, spacing: 16) {
                                LoadPainChart(injury: injury)
                                SymmetrySection(injury: injury)
                            }
                            .padding(.top, 8)
                        }
                        .font(.headline)
                    }
                    DashboardCard {
                        DisclosureGroup("Details", isExpanded: $showDetails) {
                            VStack(alignment: .leading, spacing: 8) {
                                LabeledContent("Side", value: Format.side(injury.side))
                                LabeledContent("Began", value: IncomingRecordsView.onset(injury))
                                LabeledContent("Tissues", value: tissueNames(injury).joined(separator: ", "))
                                if !injury.mechanism.isEmpty { LabeledContent("How it happened", value: injury.mechanism) }
                                if !injury.notes.isEmpty { Text(injury.notes) }
                            }
                            .font(.body)
                            .padding(.top, 8)
                        }
                        .font(.headline)
                    }
                }
                .padding(16)
                .animation(.default, value: model.checkInRound.map(\.id))
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(injury.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    ShareReportMenu(injury: injury) { previewing = true }
                }
                ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } }
            }
            .navigationDestination(isPresented: $previewing) { TherapistReportView(injury: injury) }
            .sheet(isPresented: $logging) { LogPainSheet(injuryID: injury.id) }
            .sheet(isPresented: $editing) { InjuryEditorView(injury: injury) }
            .sheet(isPresented: $planning) { InjuryPlanEditorView(injury: injury) }
        } else {
            ContentUnavailableView("Injury removed", systemImage: "bandage")
                .onAppear { dismiss() }
        }
    }

    private func tissueNames(_ injury: Injury) -> [String] {
        injury.tissues.compactMap { model.library.tissue($0)?.name }
    }
}

/// Name, side, day since it began, tissues and how the latest sessions sat
/// against the limits, with the Log pain button.
struct InjuryHeaderCard: View {
    @Environment(AppModel.self) private var model
    let injury: Injury
    let onLogPain: () -> Void

    var body: some View {
        let status = CoreStandIn.limitStatus(model.ruleChecks(for: injury), hasRule: injury.plan?.rule != nil)
        DashboardCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "bandage").symbolRenderingMode(.hierarchical).foregroundStyle(Palette.injury)
                        .accessibilityHidden(true)
                    Text(injury.label).font(.title3.bold())
                    SideChip(side: injury.side)
                }
                Text(injury.isActive ? "Day \(injury.dayNumber()) since \(injury.onset.readable)"
                                     : "Resolved \(injury.resolvedOn?.readable ?? "")")
                    .font(.subheadline).foregroundStyle(.secondary)
                let names = injury.tissues.compactMap { model.library.tissue($0)?.name }
                if !names.isEmpty {
                    WrapStack(spacing: 6) {
                        ForEach(names, id: \.self) { name in
                            Text(name).font(.footnote)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Tissues: \(names.joined(separator: ", "))")
                }
                if let status { LimitStatusLine(text: status.text, outcome: status.outcome) }
                if injury.isActive {
                    Button(action: onLogPain) {
                        Label("Log pain", systemImage: "waveform.path.ecg").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.injury)
                    .controlSize(.large)
                }
            }
        }
    }
}
