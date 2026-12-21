import Charts
import RehabitCore
import SwiftUI

/// Pain and own load for every active injury, one under the other on the same
/// days. One site at a time invites reading its pain as an answer to its load;
/// side by side, sites that rise, fall and stay flat under similar loads show.
/// No figure for how closely the two go together is given for a single site.
struct AllSitesView: View {
    @Environment(AppModel.self) private var model
    @State private var weeks = 4

    var body: some View {
        let injuries = model.injuries.filter(\.isActive).sorted { $0.label < $1.label }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PeriodPicker(weeks: $weeks)
                ForEach(injuries) { injury in
                    DashboardCard { SitePanel(injury: injury, days: model.timeline(for: injury, days: weeks * 7)) }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Every site")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { InfoButton(topic: .painAndLoad) } }
        .accessibilityIdentifier("all-sites")
    }
}

/// One site: its pain on 0 to 10, and under it the load on its own side.
private struct SitePanel: View {
    let injury: Injury
    let days: [InjuryDay]

    var body: some View {
        let span = Format.date(days.first?.day ?? Day(Date()))...Format.date((days.last?.day ?? Day(Date())).adding(1))
        let answers = days.filter { $0.painHigh != nil }
        VStack(alignment: .leading, spacing: 6) {
            Text(injury.label).font(.subheadline.weight(.semibold))
            Chart {
                ForEach(answers) { d in
                    LineMark(x: .value("Day", Format.date(d.day).addingTimeInterval(12 * 3600)), y: .value("Pain", d.painHigh ?? 0))
                        .foregroundStyle(Palette.injury)
                    PointMark(x: .value("Day", Format.date(d.day).addingTimeInterval(12 * 3600)), y: .value("Pain", d.painHigh ?? 0))
                        .foregroundStyle(Palette.injury).symbolSize(18)
                }
            }
            .chartXScale(domain: span)
            .chartYScale(domain: 0...10)
            .chartYAxis { AxisMarks(position: .leading, values: [0, 5, 10]) { _ in AxisGridLine(); AxisValueLabel().font(.caption2) } }
            .chartXAxis(.hidden)
            .frame(height: 70)
            // Room between the pain scale's 0 and the load scale's top label.
            .padding(.bottom, 10)
            Chart {
                ForEach(days) { d in
                    BarMark(x: .value("Day", Format.date(d.day), unit: .day), y: .value("Effective reps", d.load))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .chartXScale(domain: span)
            // Aligned labels stay inside the card at both ends of the span.
            .chartXAxis { AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.caption2) } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 2)) { _ in AxisGridLine(); AxisValueLabel().font(.caption2) } }
            .frame(height: 60)
            Text(answers.isEmpty ? "No pain answers in this period. Below: effective reps a day."
                                 : "Highest answer of each day, \(Format.count(answers.count, "day")). Below: effective reps a day.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(injury.label)
        .accessibilityValue(spoken(answers))
    }

    private func spoken(_ answers: [InjuryDay]) -> String {
        let load = days.reduce(0) { $0 + $1.load }
        let pain = answers.first.flatMap { first in answers.last.map { "pain \(Format.number(first.painHigh)) on \(first.day.readable), \(Format.number($0.painHigh)) on \($0.day.readable)" } }
        return "\(pain ?? "no pain answers"), \(Int(load.rounded())) effective reps in all"
    }
}
