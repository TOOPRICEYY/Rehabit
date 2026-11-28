import Charts
import RehabitCore
import SwiftUI

/// Body weight: today's reading, and the last 90 days as a chart. Readings
/// from Apple Health or a scale appear on the chart too.
struct BodyWeightView: View {
    @Environment(AppModel.self) private var model
    @State private var bodyweight: Double?
    @State private var status = ""

    var body: some View {
        let unit = model.profile.unit
        Form {
            Section {
                HStack {
                    Text("Today")
                    Spacer()
                    NumberField(title: unit.rawValue, value: $bodyweight, width: 90)
                        .accessibilityLabel("Body weight in \(unit == .lb ? "pounds" : "kilograms")")
                    Button("Save") { save() }
                        .buttonStyle(.borderless)
                        .disabled(bodyweight == nil)
                        .accessibilityLabel("Save body weight for today")
                }
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Used where you are the load, such as push-ups and pull-ups.")
            }
            Section {
                BodyweightChart(unit: unit)
            }
        }
        .navigationTitle("Body weight")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { bodyweight = shown(model.profile) }
        .keyboardDoneButton()
        .scrollDismissesKeyboard(.interactively)
    }

    /// Body weight as the field shows it: in the chosen unit, to one decimal.
    private func shown(_ profile: Profile) -> Double? {
        profile.bodyweightKg.map { ($0 / profile.unit.kilograms * 10).rounded() / 10 }
    }

    /// Records the typed weight as today's reading, which also becomes the profile's weight.
    private func save() {
        guard let bodyweight else { return }
        let unit = model.profile.unit
        model.logBodyweight(bodyweight * unit.kilograms)
        if let error = model.lastError {
            status = error
        } else {
            status = "Saved \(Format.weight(bodyweight * unit.kilograms, unit)) for today."
            self.bodyweight = shown(model.profile)
        }
        dismissKeyboard()
    }
}

// MARK: - Body weight chart

/// Body weight over the last 90 days in the person's unit: what was typed in
/// here and what Apple Health or a scale reported, one value a day.
private struct BodyweightChart: View {
    @Environment(AppModel.self) private var model
    let unit: WeightUnit

    var body: some View {
        let today = Day(Date())
        let points = model.bodyweightHistory.filter { $0.day >= today.adding(-90) && $0.day <= today }
        if let first = points.first, let last = points.last {
            // A fixed range around the readings: with one reading, or a flat run,
            // an automatic scale has no height and draws no labels.
            let values = points.map { $0.kg / unit.kilograms }
            let low = values.min() ?? 0, high = values.max() ?? 0
            let pad = max(unit == .lb ? 4 : 2, (high - low) * 0.2)
            VStack(alignment: .leading, spacing: 6) {
                Text("Last 90 days").font(.subheadline.weight(.semibold))
                Chart {
                    ForEach(points, id: \.day) { point in
                        LineMark(x: .value("Day", Format.date(point.day), unit: .day),
                                 y: .value("Body weight", point.kg / unit.kilograms))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Day", Format.date(point.day), unit: .day),
                                  y: .value("Body weight", point.kg / unit.kilograms))
                            .symbolSize(points.count > 30 ? 12 : 30)
                    }
                }
                .chartYScale(domain: (low - pad).rounded(.down)...(high + pad).rounded(.up))
                .chartXScale(domain: Format.date(today.adding(-90))...Format.date(today.adding(1)))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text("\(v.formatted(.number.precision(.fractionLength(0)))) \(unit.rawValue)") }
                        }
                    }
                }
                .frame(height: 140)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Body weight chart, last 90 days")
                .accessibilityValue(points.count == 1
                    ? "One reading: \(Format.weight(last.kg, unit)) on \(last.day.readable)"
                    : "\(points.count) readings, from \(Format.weight(first.kg, unit)) on \(first.day.readable) to \(Format.weight(last.kg, unit)) on \(last.day.readable)")
                Text("Latest \(Format.weight(last.kg, unit)) on \(last.day.readable)")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
        } else {
            Text("No body weight saved in the last 90 days.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
