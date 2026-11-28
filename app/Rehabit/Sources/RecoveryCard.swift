import Charts
import RehabitCore
import SwiftUI

// MARK: - Data

/// A recovery reading with the daily values behind it, for a sparkline.
struct RecoverySeries: Identifiable {
    struct Point: Identifiable {
        /// Days before the last day drawn: 0 is that day, -34 the first.
        let offset: Int
        let value: Double
        var id: Int { offset }
    }
    let reading: RecoveryReading
    let points: [Point]
    var id: String { reading.id }
    /// The days drawn: this week and the four before it.
    static let days = 35
}

extension RecoveryReading {
    /// "HRV", "Resting HR": short enough for a row title.
    var shortName: String {
        switch metric {
        case MetricName.hrv: "HRV"
        case MetricName.hrvSDNN: "HRV (Health)"
        case MetricName.restingHeartRate: "Resting HR"
        case MetricName.sleepMinutes: "Sleep"
        case MetricName.steps: "Steps"
        default: name
        }
    }

    /// The values are a daily (or nightly) average, never a weekly total.
    var perDay: String {
        metric == MetricName.sleepMinutes || metric == MetricName.hrv || metric == MetricName.hrvSDNN ? "a night" : "a day"
    }

    /// "48 ms – 60 ms".
    var usualRangeText: String { "\(text(usualLow)) – \(text(usualHigh))" }

    /// Below or above the usual range, or nil inside it.
    var outsideWord: String? {
        if recentMean < usualLow { return "below" }
        if recentMean > usualHigh { return "above" }
        return nil
    }
}

/// The readings and their series, kept until the stored records or the clock
/// change. Reading them costs several SQL queries, so not on every render.
final class RecoveryCache {
    private var key: (revision: Int, tick: Int)?
    private var value: [RecoverySeries] = []

    func series(_ model: AppModel) -> [RecoverySeries] {
        let key = (model.revision, model.tick)
        if let old = self.key, old == key { return value }
        self.key = key
        value = Self.build(model)
        return value
    }

    func readings(_ model: AppModel) -> [RecoveryReading] { series(model).map(\.reading) }

    private static func build(_ model: AppModel) -> [RecoverySeries] {
        model.recoveryReadings().map { reading in
            let end = max(Day(Date()), reading.latestDay)
            var byDay: [Day: Double] = [:]
            for m in model.dailyMetrics(reading.metric)
            where m.value.isFinite && m.value > 0 && m.day <= end && end.days(since: m.day) < RecoverySeries.days {
                // Steps: the larger reading of each day, as the reading does. Others: its one device.
                if reading.source == "all" { byDay[m.day] = max(byDay[m.day] ?? 0, m.value) }
                else if m.source == reading.source { byDay[m.day] = m.value }
            }
            let points = byDay.map { RecoverySeries.Point(offset: -end.days(since: $0.key), value: $0.value) }
                .sorted { $0.offset < $1.offset }
            return RecoverySeries(reading: reading, points: points)
        }
    }
}

// MARK: - Body tab section

/// Recovery readings on the Body tab: one small chart each, the line the
/// daily values over five weeks and the band the person's usual range. It
/// describes; it does not score the week or say whether to train. Nothing
/// shows until a measure has about three weeks of readings.
struct RecoveryCard: View {
    @Environment(AppModel.self) private var model
    @State private var cache = RecoveryCache()

    var body: some View {
        let all = cache.series(model)
        if !all.isEmpty {
            DashboardCard(title: "Recovery", systemImage: "heart.text.square", tint: .pink) {
                InfoButton(topic: .recoveryRange)
            } content: {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(all) { series in
                        RecoverySparklineRow(series: series)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recovery-card")
        }
    }
}

/// One measure: its name, this week's average and a sparkline against the usual band.
struct RecoverySparklineRow: View {
    let series: RecoverySeries
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let reading = series.reading
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { title; Spacer(minLength: 8); value }
                VStack(alignment: .leading, spacing: 2) { title; value }
            }
            HStack(spacing: 4) {
                if let word = reading.outsideWord {
                    Image(systemName: word == "below" ? "arrow.down" : "arrow.up")
                        .font(.caption.weight(.bold))
                    Text("\(word) usual \(reading.usualRangeText)")
                } else {
                    Text("usual \(reading.usualRangeText)")
                }
            }
            .font(.footnote)
            .foregroundStyle(reading.outsideWord == nil ? .secondary : .primary)
            RecoverySparkline(series: series)
        }
        // The core's full sentence, with the counts behind it, is for VoiceOver.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.sentence)
        .accessibilityIdentifier("recovery-\(reading.metric)")
    }

    private var title: some View {
        Text(series.reading.shortName).font(.subheadline.weight(.semibold))
    }

    private var value: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(series.reading.text(series.reading.recentMean))
                .font(.headline.monospacedDigit())
                .fontDesign(.rounded)
            Text("\(series.reading.perDay), last 7 days").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// The daily values as a line over the usual range as a band.
struct RecoverySparkline: View {
    let series: RecoverySeries
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 44

    var body: some View {
        let reading = series.reading
        let values = series.points.map(\.value) + [reading.usualLow, reading.usualHigh]
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max((high - low) * 0.12, 0.5)
        let first = -(RecoverySeries.days - 1)
        Chart {
            ForEach([first, 0], id: \.self) { x in
                AreaMark(x: .value("Day", x), yStart: .value("Usual low", reading.usualLow),
                         yEnd: .value("Usual high", reading.usualHigh))
                    .foregroundStyle(Color.secondary.opacity(0.2))
            }
            ForEach(series.points) { point in
                LineMark(x: .value("Day", point.offset), y: .value(reading.shortName, point.value))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let last = series.points.last {
                PointMark(x: .value("Day", last.offset), y: .value(reading.shortName, last.value))
                    .foregroundStyle(Color.accentColor)
                    .symbolSize(18)
            }
        }
        .chartXScale(domain: first...0)
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Flags, for Today

/// Only the recovery readings outside the person's usual range, one line each:
/// "HRV 41 ms · below your usual 48 ms – 60 ms". Shows nothing when every
/// reading is within usual, so the host decides what to say then; use
/// `RecoveryFlags.flagged(_:)` to know in advance.
///
///     RecoveryFlags()                       // reads the model, cached
///     RecoveryFlags(readings: model.today().recovery)   // the list Today already has
struct RecoveryFlags: View {
    @Environment(AppModel.self) private var model
    @State private var cache = RecoveryCache()
    private let given: [RecoveryReading]?

    /// Reads `model.recoveryReadings()` itself, again only when the stored records or the clock change.
    init() { given = nil }
    /// Uses readings the host already has.
    init(readings: [RecoveryReading]) { given = readings }

    /// The readings that are outside usual.
    static func flagged(_ readings: [RecoveryReading]) -> [RecoveryReading] { readings.filter(\.isOutsideUsual) }

    var body: some View {
        let flagged = Self.flagged(given ?? cache.readings(model))
        if !flagged.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(flagged) { reading in
                    Label {
                        Text("\(reading.shortName) \(reading.text(reading.recentMean)) \(reading.perDay)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                        + Text(" · \(reading.outsideWord ?? "outside") your usual \(reading.usualRangeText)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: reading.outsideWord == "below" ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.pink)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(reading.sentence)
                    .accessibilityIdentifier("recovery-flag-\(reading.metric)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
