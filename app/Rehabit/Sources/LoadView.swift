import RehabitCore
import SwiftUI

/// The Body tab, one scroll: the week, the figures coloured by load, the
/// legend, the tissues ranked (injured first), then recovery readings.
/// Descriptions of load, not advice.
struct LoadView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("heatReading") private var storedReading = HeatReading.versusUsual
    @State private var weeksAgo = 0
    @State private var selected: TissueSide?
    /// Set once the person picks a reading here, so a short history does not override it.
    @State private var pickedReading = false
    @State private var cache = BodyLoadCache()

    var body: some View {
        // Worked out once per change in the records, not per region or per render.
        let load = cache.load(model, weeksAgo: weeksAgo)
        // With no usual week yet, "This week" is shown first; the person can still switch.
        let reading = load.compared || pickedReading ? storedReading : .thisWeek
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    WeekStepper(weeksAgo: $weeksAgo, range: load.range)
                    if !load.compared {
                        Text("Not enough history yet to compare with a usual week")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    BodyHeatmapView(load: load, reading: reading, isThisWeek: weeksAgo == 0) { selected = $0 }
                    HeatLegend(reading: reading, maxWeek: load.maxWeek, compared: load.compared,
                               hasNew: load.weeks.contains(where: \.isNew),
                               hasUnknown: load.weeks.contains { $0.week > 0 && $0.usualWeek == nil })
                    TissueRankSection(load: load) { selected = $0 }
                    RecoveryCard()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Body")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { readingMenu(reading) }
                ToolbarItem(placement: .topBarTrailing) { InfoButton(topic: .effectiveReps) }
                ToolbarItem(placement: .topBarTrailing) { SettingsButton() }
            }
        }
        .sheet(item: $selected) { choice in
            TissueDetailSheet(choice: choice, weeksAgo: weeksAgo, compared: load.compared)
                .presentationDetents([.medium, .large])
        }
    }

    private func readingMenu(_ reading: HeatReading) -> some View {
        Menu {
            Picker("Colour shows", selection: Binding(get: { reading },
                                                      set: { storedReading = $0; pickedReading = true })) {
                Label("Versus usual", systemImage: "arrow.left.arrow.right").tag(HeatReading.versusUsual)
                Label("This week", systemImage: "calendar").tag(HeatReading.thisWeek)
            }
        } label: {
            Label("Colour shows \(reading == .versusUsual ? "Versus usual" : "This week")", systemImage: "paintpalette")
        }
        .accessibilityIdentifier("reading-menu")
    }
}
