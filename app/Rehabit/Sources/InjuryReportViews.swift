import Charts
import RehabitCore
import SwiftUI

/// Load on the injured side per day (and the other side, lighter), and under
/// it the day's pain on its own 0 to 10 scale. Two panels over one set of days:
/// drawn on top of each other they would look like cause and effect.
struct LoadPainChart: View {
    /// What the bars count.
    enum Measure: String, CaseIterable { case effectiveReps, weightMoved }

    @Environment(AppModel.self) private var model
    let injury: Injury
    @State private var weeks = 4
    @State private var measure = Measure.effectiveReps
    @State private var selected: Date?

    /// The day's bar on the injured side and the other, in the chosen measure.
    private func amounts(_ d: InjuryDay) -> (injured: Double, other: Double?) {
        switch measure {
        case .effectiveReps: return (d.load, d.otherLoad)
        case .weightMoved:
            let kg = model.profile.unit.kilograms
            return (d.volumeKg / kg, d.otherVolumeKg.map { $0 / kg })
        }
    }

    var body: some View {
        let days = model.timeline(for: injury, days: weeks * 7)
        let unit = model.profile.unit.rawValue
        let span = Format.date(days.first?.day ?? Day(Date()))...Format.date((days.last?.day ?? Day(Date())).adding(1))
        let sideName = injury.side == .both ? (measure == .weightMoved ? "Weight moved" : "Load") : "\(Format.side(injury.side)) side"
        VStack(alignment: .leading, spacing: 10) {
            PeriodPicker(weeks: $weeks)
            Picker("Bars show", selection: $measure) {
                Text("Effective reps").tag(Measure.effectiveReps)
                Text("Weight moved").tag(Measure.weightMoved)
            }
            .pickerStyle(.segmented)
            let unweighed = days.reduce(0) { $0 + $1.unweighedSets }
            if measure == .weightMoved && unweighed > 0 {
                Text("\(Format.count(unweighed, "set")) had no weight known.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Chart {
                ForEach(days) { d in
                    let date = Format.date(d.day)
                    let amount = amounts(d)
                    BarMark(x: .value("Day", date, unit: .day), y: .value("Load", amount.injured))
                        .foregroundStyle(by: .value("Series", sideName))
                        .position(by: .value("Side", "injured"))
                    if let other = amount.other {
                        BarMark(x: .value("Day", date, unit: .day), y: .value("Load", other))
                            .foregroundStyle(by: .value("Series", "Other side"))
                            .position(by: .value("Side", "other"))
                    }
                }
                if let selected {
                    RuleMark(x: .value("Day", selected, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                }
            }
            .chartForegroundStyleScale([sideName: Color.accentColor, "Other side": Color.accentColor.opacity(0.3)])
            .onAppear {
                // The latest day with anything in it starts selected, so its numbers show.
                if selected == nil, let last = days.last(where: { $0.load > 0 || $0.painHigh != nil || $0.setPain != nil }) {
                    selected = Format.date(last.day)
                }
            }
            .chartXScale(domain: span)
            .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine(); AxisValueLabel().font(.caption2) } }
            .chartXAxis(.hidden)
            .chartOverlay { proxy in tapToSelect(proxy) }
            .frame(height: 140)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(measure == .weightMoved ? "Weight moved in \(unit)" : "Effective reps") on the \(injury.side == .both ? "injury" : sideName.lowercased()) and pain over \(weeks) weeks")
            .accessibilityValue(detailText(days) ?? "No day chosen")
            .accessibilityHint("Swipe up or down to move between days")
            .accessibilityAdjustableAction { direction in
                // VoiceOver steps through the days instead of tapping on the chart.
                let all = days.map { Format.date($0.day) }
                guard !all.isEmpty else { return }
                let at = selected.flatMap { s in all.firstIndex { Calendar.current.isDate($0, inSameDayAs: s) } } ?? all.count - 1
                switch direction {
                case .increment: selected = all[min(at + 1, all.count - 1)]
                case .decrement: selected = all[max(at - 1, 0)]
                @unknown default: break
                }
            }

            Text("Pain, 0 to 10").font(.caption).foregroundStyle(.secondary)
            Chart {
                ForEach(days) { d in
                    let date = Format.date(d.day)
                    if let low = d.painLow, let high = d.painHigh {
                        RuleMark(x: .value("Day", date, unit: .day), yStart: .value("Pain", low),
                                 yEnd: .value("Pain", max(high, low + 0.15)))
                            .lineStyle(StrokeStyle(lineWidth: 4, lineCap: .round))
                            .foregroundStyle(Color.pink)
                        PointMark(x: .value("Day", date, unit: .day), y: .value("Pain", high))
                            .symbolSize(30)
                            .foregroundStyle(Color.pink)
                    }
                    if let during = d.setPain {
                        PointMark(x: .value("Day", date, unit: .day), y: .value("Pain", during))
                            .symbol(.triangle)
                            .symbolSize(50)
                            .foregroundStyle(Color.purple)
                    }
                    if let flare = d.flare {
                        PointMark(x: .value("Day", date, unit: .day), y: .value("Pain", flare))
                            .symbol(.diamond)
                            .symbolSize(70)
                            .foregroundStyle(Color.orange)
                    }
                }
                if let selected {
                    RuleMark(x: .value("Day", selected, unit: .day))
                        .foregroundStyle(Color.secondary.opacity(0.4))
                }
            }
            .chartXScale(domain: span)
            .chartYScale(domain: 0...10)
            .chartYAxis { AxisMarks(position: .leading, values: [0, 5, 10]) { _ in AxisGridLine(); AxisValueLabel().font(.caption2) } }
            // Aligned labels stay inside the card at both ends of the span.
            .chartXAxis { AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated).day()).font(.caption2) } }
            .chartOverlay { proxy in tapToSelect(proxy) }
            .frame(height: 110)
            .accessibilityHidden(true)          // its numbers are in the day's line, read with the chart above

            dayDetail(days)
            HStack(spacing: 14) {
                legend(Color.pink, "pain range", line: true)
                HStack(spacing: 4) {
                    Image(systemName: "triangle.fill").foregroundStyle(Color.purple)
                    Text("pain during sets").foregroundStyle(.secondary)
                }
                legend(Color.orange, "flare-up", line: false)
            }
            .font(.caption)
        }
    }

    private func tapToSelect(_ proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            Rectangle().fill(Color.clear).contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    guard let plot = proxy.plotFrame else { return }
                    selected = proxy.value(atX: tap.location.x - geo[plot].origin.x, as: Date.self)
                })
        }
    }

    @ViewBuilder private func dayDetail(_ days: [InjuryDay]) -> some View {
        if let text = detailText(days) {
            Text(text).font(.subheadline)
        } else {
            Text("Touch a day to see its numbers.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func detailText(_ days: [InjuryDay]) -> String? {
        if let selected, let d = days.first(where: { Calendar.current.isDate(Format.date($0.day), inSameDayAs: selected) }) {
            let amount = amounts(d)
            let what = measure == .weightMoved ? "weight moved" : "effective reps"
            let suffix = measure == .weightMoved ? " \(model.profile.unit.rawValue)" : ""
            var parts = [d.day.readable, d.trained ? "session" : "no session",
                         "\(what) \(Int(amount.injured.rounded()))\(suffix)"]
            if let other = amount.other { parts.append("other side \(Int(other.rounded()))\(suffix)") }
            if let low = d.painLow, let high = d.painHigh {
                parts.append(low == high ? "pain \(Format.number(low))" : "pain \(Format.number(low)) to \(Format.number(high))")
            }
            if let during = d.setPain { parts.append("pain during sets up to \(Format.number(during))") }
            if let flare = d.flare { parts.append("flare-up \(Format.number(flare))") }
            return parts.joined(separator: " · ")
        }
        return nil
    }

    private func legend(_ color: Color, _ text: String, line: Bool) -> some View {
        HStack(spacing: 4) {
            if line { Capsule().fill(color).frame(width: 4, height: 12) } else { Image(systemName: "diamond.fill").foregroundStyle(color) }
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// 2, 4, 8 or 12 weeks, for the chart and the report.
struct PeriodPicker: View {
    @Binding var weeks: Int

    var body: some View {
        Picker("Period", selection: $weeks) {
            Text("2 weeks").tag(2)
            Text("4 weeks").tag(4)
            Text("8 weeks").tag(8)
            Text("12 weeks").tag(12)
        }
        .pickerStyle(.segmented)
    }
}

/// A report made only when it is shared, so building a menu of them costs nothing.
struct LazyReport: Transferable {
    let title: String
    let make: @MainActor () -> String

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (report: LazyReport) in await report.make() }
    }
}

/// Shares one injury's report, or one for several, as text.
struct ReportShareLink: View {
    let title: String
    let label: String
    var systemImage = "doc.text"
    let make: @MainActor () -> String

    var body: some View {
        ShareLink(item: LazyReport(title: title, make: make), subject: Text(title), preview: SharePreview(title)) {
            Label(label, systemImage: systemImage)
        }
    }
}

/// The core's plain report, shown, shared as text, or saved as a PDF.
struct TherapistReportView: View {
    @Environment(AppModel.self) private var model
    let injury: Injury
    @State private var weeks = 4
    @State private var pdf: URL?
    /// Each PDF made here, removed when the report closes: it holds health data.
    @State private var made: [URL] = []

    var body: some View {
        let text = model.reportText(for: injury, days: weeks * 7)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PeriodPicker(weeks: $weeks)
                Group {
                    if let pdf {
                        ShareLink(item: pdf) { Label("Share PDF", systemImage: "doc.richtext") }
                    } else {
                        Button {
                            pdf = renderPDF(text)
                            if let pdf { made.append(pdf) }
                        } label: { Label("Make a PDF", systemImage: "doc.richtext") }
                    }
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
                MarkdownReport(text: text)
            }
            .padding(16)
        }
        .navigationTitle("Report")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: text, subject: Text("Rehabit report: \(injury.label)"),
                          preview: SharePreview("Rehabit report: \(injury.label)")) {
                    Label("Share text", systemImage: "square.and.arrow.up")
                }
            }
        }
        .onChange(of: weeks) { _, _ in pdf = nil }
        .onDisappear {
            for url in made { try? FileManager.default.removeItem(at: url) }
            made = []; pdf = nil
        }
    }

    /// The same report laid out on A4-ish pages (a tall page, split by height).
    @MainActor private func renderPDF(_ text: String) -> URL? {
        let width: CGFloat = 595, pageHeight: CGFloat = 842, margin: CGFloat = 36
        let renderer = ImageRenderer(content: MarkdownReport(text: text)
            .padding(margin).frame(width: width, alignment: .leading)
            .environment(\.colorScheme, .light).background(Color.white))
        let safe = injury.label.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Rehabit report - \(safe).pdf")
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(x: 0, y: 0, width: width, height: pageHeight)
            guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            var offset: CGFloat = 0
            repeat {
                pdf.beginPDFPage(nil)
                pdf.translateBy(x: 0, y: pageHeight - size.height + offset)
                draw(pdf)
                pdf.endPDFPage()
                offset += pageHeight
            } while offset < size.height
            pdf.closePDF()
            ok = true
        }
        if ok {
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        }
        return ok ? url : nil
    }
}

/// A small Markdown renderer for the report: headings, paragraphs and lists
/// line by line, and pipe tables as a grid.
struct MarkdownReport: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let line):
                    Text(inline(line)).font(level == 1 ? .title2.bold() : level == 2 ? .headline : .subheadline.bold())
                        .padding(.top, level == 1 ? 0 : 6)
                case .paragraph(let line):
                    Text(inline(line)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                case .table(let rows):
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                            GridRow {
                                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                                    Text(inline(cell)).font(index == 0 ? .caption.bold() : .caption)
                                }
                            }
                            if index == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                        }
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .textSelection(.enabled)
    }

    enum Block { case heading(Int, String), paragraph(String), table([[String]]) }

    private var blocks: [Block] {
        var out: [Block] = [], table: [[String]] = []
        func flush() { if !table.isEmpty { out.append(.table(table)); table = [] } }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") {
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                // Skip the |---|---| separator row.
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
                continue
            }
            flush()
            if line.isEmpty { continue }
            let hashes = line.prefix { $0 == "#" }.count
            if hashes > 0 { out.append(.heading(hashes, String(line.dropFirst(hashes)).trimmingCharacters(in: .whitespaces))) }
            else { out.append(.paragraph(line.hasPrefix("- ") ? "•  " + line.dropFirst(2) : line)) }
        }
        flush()
        return out
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s)) ?? AttributedString(s)
    }
}

/// Pain since the injury began: answers to check-ins as a line, flare-ups as
/// bolts, pain during sets as faint bars on session days, and the plan's
/// limit as a dashed line.
struct PainTrendChart: View {
    enum Range: String, CaseIterable { case twoWeeks = "2w", sixWeeks = "6w", all = "All" }

    @Environment(AppModel.self) private var model
    let injury: Injury
    let onLogPain: () -> Void
    @State private var range = Range.all

    var body: some View {
        let onset = injury.earliestOnset
        let today = Day(Date())
        let sinceOnset = max(1, today.days(since: onset) + 1)
        let span: Int = switch range {
        case .twoWeeks: min(14, sinceOnset)
        case .sixWeeks: min(42, sinceOnset)
        case .all: min(sinceOnset, 366)
        }
        let first = today.adding(-span + 1)
        let start = Format.date(first)
        let end = Format.date(today.adding(1))
        let readings = model.painHistory(for: injury)
            .filter { $0.pain != nil && ($0.answeredAt ?? $0.dueAt) >= start }
            .sorted { ($0.answeredAt ?? $0.dueAt) < ($1.answeredAt ?? $1.dueAt) }
        let answers = readings.filter { $0.moment != .flare }
        let flares = readings.filter { $0.moment == .flare }
        let timeline = model.timeline(for: injury, days: span).filter { $0.day >= first }
        let during = timeline.filter { $0.setPain != nil }
        // Days a session or an activity loaded the injury, set pain or not.
        let trained = timeline.filter(\.trained)
        let limit = injury.plan?.rule?.duringMax

        VStack(alignment: .leading, spacing: 10) {
            if readings.isEmpty && during.isEmpty && trained.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(range == .all ? "No pain readings yet" : "No pain readings in this period")
                        .foregroundStyle(.secondary)
                    if range == .all {
                        Button(action: onLogPain) { Label("Log pain", systemImage: "waveform.path.ecg") }
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            } else {
                Chart {
                    ForEach(trained) { d in
                        PointMark(x: .value("Day", Format.date(d.day).addingTimeInterval(12 * 3600)), y: .value("Pain", 0))
                            .symbol(.square)
                            .symbolSize(18)
                            .foregroundStyle(Palette.injury.opacity(0.6))
                            .accessibilityLabel("\(d.day.readable), session")
                    }
                    ForEach(during) { d in
                        RuleMark(x: .value("Day", Format.date(d.day).addingTimeInterval(12 * 3600)),
                                 yStart: .value("Pain", 0), yEnd: .value("Pain", d.setPain ?? 0))
                            .lineStyle(StrokeStyle(lineWidth: 6, lineCap: .round))
                            .foregroundStyle(Palette.injury.opacity(0.25))
                            .accessibilityLabel("\(d.day.readable), pain during sets")
                            .accessibilityValue(Format.number(d.setPain))
                    }
                    ForEach(answers) { check in
                        let at = check.answeredAt ?? check.dueAt
                        LineMark(x: .value("Time", at), y: .value("Pain", check.pain ?? 0))
                            .foregroundStyle(Palette.injury)
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Time", at), y: .value("Pain", check.pain ?? 0))
                            .foregroundStyle(Palette.pain(check.pain))
                            .symbolSize(40)
                            .accessibilityLabel("\(at.formatted(date: .abbreviated, time: .shortened)), \(check.moment.label)")
                            .accessibilityValue("Pain \(Format.number(check.pain))")
                    }
                    ForEach(flares) { check in
                        let at = check.answeredAt ?? check.dueAt
                        PointMark(x: .value("Time", at), y: .value("Pain", check.pain ?? 0))
                            .symbol {
                                Image(systemName: "bolt.fill").font(.caption).foregroundStyle(Palette.warning)
                            }
                            .accessibilityLabel("\(at.formatted(date: .abbreviated, time: .shortened)), flare-up")
                            .accessibilityValue("Pain \(Format.number(check.pain))")
                    }
                    if let limit {
                        RuleMark(y: .value("Limit", limit))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .foregroundStyle(Palette.warning)
                            .annotation(position: .top, alignment: .leading) {
                                Text("limit \(Format.number(limit))").font(.caption2).foregroundStyle(.secondary)
                            }
                            .accessibilityLabel("Limit")
                            .accessibilityValue("Pain \(Format.number(limit))")
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: 0...10)
                .chartYAxis { AxisMarks(position: .leading, values: [0, 5, 10]) }
                .frame(height: 180)
                .accessibilityIdentifier("pain-trend-chart")
                legend(hasFlares: !flares.isEmpty, hasDuring: !during.isEmpty, hasSessions: !trained.isEmpty, hasLimit: limit != nil)
            }
            if sinceOnset > 14 {
                Picker("Period", selection: $range) {
                    Text("2 weeks").tag(Range.twoWeeks)
                    if sinceOnset > 42 { Text("6 weeks").tag(Range.sixWeeks) }
                    Text("Since it began").tag(Range.all)
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private func legend(hasFlares: Bool, hasDuring: Bool, hasSessions: Bool, hasLimit: Bool) -> some View {
        WrapStack(spacing: 12) {
            HStack(spacing: 4) {
                Capsule().fill(Palette.injury).frame(width: 14, height: 3)
                Text("check-ins")
            }
            if hasFlares {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill").foregroundStyle(Palette.warning)
                    Text("flare-up")
                }
            }
            if hasDuring {
                HStack(spacing: 4) {
                    Capsule().fill(Palette.injury.opacity(0.3)).frame(width: 5, height: 12)
                    Text("during sets")
                }
            }
            if hasSessions {
                HStack(spacing: 4) {
                    Rectangle().fill(Palette.injury.opacity(0.6)).frame(width: 6, height: 6)
                    Text("session")
                }
            }
            if hasLimit {
                HStack(spacing: 4) {
                    Rectangle().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).foregroundStyle(Palette.warning)
                        .frame(width: 14, height: 0.5)
                    Text("limit")
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
