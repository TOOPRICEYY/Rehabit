import Charts
import RehabitCore
import SwiftUI

/// A tissue on one side, as chosen on the body map.
struct TissueSide: Identifiable, Hashable {
    let tissue: String
    let side: Side
    var id: String { tissue + "|" + side.rawValue }
}

/// Front and back figures, each muscle and tendon coloured by its load.
/// Side by side, or one above the other at accessibility text sizes.
struct BodyHeatmapView: View {
    let load: BodyLoad
    let reading: HeatReading
    /// True for the week ending today, for the empty-state wording.
    let isThisWeek: Bool
    let onSelect: (TissueSide) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let figures = ForEach(BodyView.allCases, id: \.self) { view in
            FigureView(view: view, load: load, reading: reading, onSelect: onSelect)
        }
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 20) { figures }
            } else {
                HStack(alignment: .top, spacing: 12) { figures }
            }
        }
        .frame(maxWidth: .infinity)
        .overlay {
            if load.weeks.allSatisfy({ $0.week == 0 }) {
                Text(isThisWeek && load.weeks.isEmpty ? "Log a workout to see load on the body."
                                                      : "No load logged this week.")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
            }
        }
    }
}

/// Earlier and later week, with the week shown between them.
struct WeekStepper: View {
    @Binding var weeksAgo: Int
    let range: String
    static let furthest = 4

    var body: some View {
        HStack(spacing: 8) {
            Button {
                weeksAgo = min(Self.furthest, weeksAgo + 1)
            } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
            }
            .disabled(weeksAgo >= Self.furthest)
            .accessibilityLabel("Earlier week")
            VStack(spacing: 0) {
                Text(weeksAgo == 0 ? "Last 7 days" : weeksAgo == 1 ? "The week before" : "\(weeksAgo) weeks back")
                    .font(.subheadline.weight(.semibold))
                Text(range).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            Button {
                weeksAgo = max(0, weeksAgo - 1)
            } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
            }
            .disabled(weeksAgo == 0)
            .accessibilityLabel("Later week")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 4)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
    }
}

// MARK: - A figure

struct FigureView: View {
    @Environment(AppModel.self) private var model
    let view: BodyView
    let load: BodyLoad
    let reading: HeatReading
    let onSelect: (TissueSide) -> Void

    var body: some View {
        VStack(spacing: 4) {
            Text(view == .front ? "Front" : "Back")
                .font(.caption.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .foregroundStyle(.secondary)
            GeometryReader { geometry in
                let scale = min(geometry.size.width / BodyMap.size.width, geometry.size.height / BodyMap.size.height)
                let origin = CGPoint(x: (geometry.size.width - BodyMap.size.width * scale) / 2, y: 0)
                ZStack(alignment: .topLeading) {
                    silhouette(scale: scale, origin: origin)
                    ForEach(Array(BodyMap.regions(view).enumerated()), id: \.offset) { _, region in
                        regionView(region, viewerLeft: true, scale: scale, origin: origin)
                        regionView(region, viewerLeft: false, scale: scale, origin: origin)
                    }
                    sideMarks(scale: scale, origin: origin)
                }
            }
            .aspectRatio(BodyMap.size.width / BodyMap.size.height, contentMode: .fit)
        }
        .frame(maxWidth: 260)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(view == .front ? "Front of the body" : "Back of the body")
    }

    private func silhouette(scale: CGFloat, origin: CGPoint) -> some View {
        let shapes = BodyMap.centre + BodyMap.half + BodyMap.half.map(\.mirrored)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(shapes.enumerated()), id: \.offset) { _, shape in
                EllipsePath(shape: shape, scale: scale, origin: origin)
                    .fill(Color(.tertiarySystemFill))
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func regionView(_ region: BodyRegion, viewerLeft: Bool, scale: CGFloat, origin: CGPoint) -> some View {
        let side = view.side(onViewerLeft: viewerLeft)
        let shape = EllipsePath(shape: viewerLeft ? region.shape : region.shape.mirrored, scale: scale, origin: origin)
        let week = load.week(region.tissue, side: side)
        let level = HeatLevel(week, reading: reading, maxWeek: load.maxWeek)
        let hurt = load.isInjured(region.tissue, side: side)
        ZStack {
            switch level {
            case .empty:
                shape.fill(Color(.systemBackground).opacity(0.6))
            case .unknown:
                // Loaded, with too short a record for a usual week: plain grey, not the "new" hatch.
                shape.fill(HeatColor.loadedFill)
            case .new:
                shape.fill(HeatColor.newFill)
                Stripes().stroke(HeatColor.newStripe, lineWidth: 1.2).clipShape(shape)
            case .value(let v):
                shape.fill(HeatColor.color(v, reading: reading))
            }
            shape.stroke(hurt ? Palette.injury : Color.secondary.opacity(region.isTendon ? 0.9 : 0.45),
                         style: StrokeStyle(lineWidth: hurt ? 2.2 : (region.isTendon ? 1.2 : 0.8),
                                            dash: hurt ? [3, 2] : []))
        }
        .contentShape(shape)
        .onTapGesture { onSelect(TissueSide(tissue: region.tissue, side: side)) }
        .accessibilityElement()
        .accessibilityLabel(label(region.tissue, side: side, injured: hurt))
        .accessibilityValue(value(week))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onSelect(TissueSide(tissue: region.tissue, side: side)) }
    }

    /// L and R printed on each figure, on the half that side is drawn on.
    private func sideMarks(scale: CGFloat, origin: CGPoint) -> some View {
        ForEach([true, false], id: \.self) { viewerLeft in
            Text(view.side(onViewerLeft: viewerLeft) == .left ? "L" : "R")
                .font(.caption2.weight(.heavy))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondary)
                .position(x: origin.x + (viewerLeft ? 14 : BodyMap.size.width - 14) * scale, y: 30 * scale)
                .accessibilityHidden(true)
        }
    }

    private func label(_ tissue: String, side: Side, injured: Bool) -> String {
        let name = model.library.tissue(tissue)?.name.lowercased() ?? tissue
        return "\(Format.side(side)) \(name)\(injured ? ", injured" : "")"
    }

    private func value(_ week: TissueWeek?) -> String {
        guard let week, week.week > 0 else { return "no load this week" }
        let reps = "\(Int(week.week.rounded())) effective reps"
        guard let ratio = week.ratio else { return week.isNew ? "new this week, \(reps)" : "\(reps), baseline still building" }
        return "\(Format.ratio(ratio)) usual, \(reps)"
    }
}

/// An ellipse from the body map, in view points.
struct EllipsePath: Shape {
    let shape: BodyShape
    let scale: CGFloat
    let origin: CGPoint

    func path(in _: CGRect) -> Path {
        let w = shape.width * scale, h = shape.height * scale
        let ellipse = Path(ellipseIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        let transform = CGAffineTransform(rotationAngle: shape.rotation * .pi / 180)
            .concatenating(CGAffineTransform(translationX: origin.x + shape.x * scale, y: origin.y + shape.y * scale))
        return ellipse.applying(transform)
    }
}

/// Diagonal hatching, the mark for a tissue with no usual week to compare with.
struct Stripes: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let gap: CGFloat = 4.5
        var x = rect.minX - rect.height
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += gap
        }
        return p
    }
}

// MARK: - Colour

enum HeatColor {
    static let low = (r: 0.16, g: 0.45, b: 0.86)       // blue: under usual
    static let mid = (r: 0.80, g: 0.80, b: 0.82)       // neutral grey: usual
    static let high = (r: 0.96, g: 0.52, b: 0.10)      // orange: over usual
    /// Loaded with nothing to compare with: a neutral grey hatch (purple means injury).
    static let newFill = Color.gray.opacity(0.15)
    static let newStripe = Color.gray.opacity(0.85)
    /// Loaded, with no usual week to compare with yet.
    static let loadedFill = Color.secondary.opacity(0.45)

    static func color(_ value: Double, reading: HeatReading) -> Color {
        switch reading {
        case .thisWeek:
            // One hue, faint to strong. Even the lightest load stays visible.
            return Color(red: 0.0, green: 0.6, blue: 0.68).opacity(0.3 + 0.7 * max(0, min(1, value)))
        case .versusUsual:
            let t = max(-1, min(1, value))
            let to = t < 0 ? low : high, k = abs(t)
            return Color(red: mid.r + (to.r - mid.r) * k, green: mid.g + (to.g - mid.g) * k, blue: mid.b + (to.b - mid.b) * k)
        }
    }
}

extension Format {
    /// 1.4×, 0.5×, 12×.
    static func ratio(_ ratio: Double) -> String {
        ratio >= 10 ? "\(Int(ratio.rounded()))×" : String(format: "%.1f×", ratio)
    }
}

/// The scale with numbers on it, and the marks for no load, new and injured,
/// in one row (two at accessibility sizes).
struct HeatLegend: View {
    let reading: HeatReading
    let maxWeek: Double
    var compared = true
    /// Which marks the figures use this week, so the legend lists only those.
    var hasNew = true
    var hasUnknown = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // A scale up to 0 reps says nothing; with no load, only the marks are shown.
        let hasScale = (reading == .thisWeek && maxWeek > 0) || (reading == .versusUsual && compared)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    if hasScale { scale }
                    VStack(alignment: .leading, spacing: 6) { swatches }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 12) {
                        if hasScale { scale.frame(width: 150) }
                        swatches
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        if hasScale { scale }
                        HStack(spacing: 12) { swatches }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        if hasScale { scale }
                        VStack(alignment: .leading, spacing: 6) { swatches }
                    }
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("heat-legend")
    }

    @ViewBuilder private var swatches: some View {
        swatch("none") {
            Capsule().fill(Color(.systemBackground)).overlay(Capsule().stroke(Color.secondary.opacity(0.6), lineWidth: 1))
        }
        if reading == .versusUsual {
            if hasNew {
                swatch("new") {
                    ZStack {
                        Capsule().fill(HeatColor.newFill)
                        Stripes().stroke(HeatColor.newStripe, lineWidth: 1.2).clipShape(Capsule())
                    }
                }
            }
            if hasUnknown || !compared {
                swatch("No usual week yet") { Capsule().fill(HeatColor.loadedFill) }
            }
        }
        swatch("injured") {
            Capsule().stroke(Palette.injury, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
        }
    }

    private var scale: some View {
        GeometryReader { geometry in
            let stops = (0...20).map { i -> Gradient.Stop in
                let t = Double(i) / 20
                let v = reading == .versusUsual ? t * 2 - 1 : t
                return Gradient.Stop(color: HeatColor.color(v, reading: reading), location: t)
            }
            VStack(alignment: .leading, spacing: 2) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 10)
                ZStack(alignment: .topLeading) {
                    ForEach(ticks, id: \.label) { tick in
                        Text(tick.label)
                            .monospacedDigit()
                            .fixedSize()
                            .position(x: max(12, min(geometry.size.width - 14, geometry.size.width * tick.at)), y: 0)
                    }
                }
                .padding(.top, 8)
            }
        }
        .frame(height: typeSize.isAccessibilitySize ? 56 : 30)
        .accessibilityElement()
        .accessibilityLabel(reading == .versusUsual
                            ? "Scale from half a usual week, blue, through usual, grey, to double or more, orange"
                            : "Scale from light to strong, up to \(Int(maxWeek.rounded())) effective reps")
    }

    private var ticks: [(label: String, at: Double)] {
        switch reading {
        case .versusUsual:
            // The ends and 1× only: a 1.5× tick collides with 2×+ in one row.
            return [("0.5×", 0), ("1×", 0.5), ("2×+", 1)]
        case .thisWeek:
            return [("light", 0.06), ("\(Int(maxWeek.rounded()))", 1)]
        }
    }

    private func swatch<S: View>(_ label: String, @ViewBuilder _ shape: () -> S) -> some View {
        HStack(spacing: 4) {
            shape().frame(width: 18, height: 10)
            Text(label).lineLimit(1)
        }
        .fixedSize()
    }
}

// MARK: - Detail

struct TissueDetailSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let choice: TissueSide
    let weeksAgo: Int
    var compared = true

    var body: some View {
        let detail = model.tissueDetail(choice.tissue, side: choice.side, weeksAgo: weeksAgo)
        let name = model.library.tissue(choice.tissue)?.name ?? choice.tissue
        let hurt = model.injuries.filter { $0.isActive && $0.tissues.contains(choice.tissue) && $0.side.bodySides.contains(choice.side) }
        NavigationStack {
            List {
                Section {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) { hero(detail); Spacer(); ratio(detail, alignment: .trailing) }
                        VStack(alignment: .leading, spacing: 8) { hero(detail); ratio(detail, alignment: .leading) }
                    }
                    .accessibilityElement(children: .combine)
                    WeekChart(weekly: detail.weekly, usual: detail.usualWeek.flatMap { $0 > 0 ? $0 : nil },
                              ratio: detail.ratio)
                    ForEach(hurt) { injury in
                        Label(injury.label, systemImage: "bandage.fill")
                            .foregroundStyle(Palette.injury)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                ForEach(hurt) { injury in
                    WeightMovedSection(injury: injury, weeksAgo: weeksAgo)
                }
                let sessions = sessions(for: detail)
                if !sessions.isEmpty {
                    Section(weeksAgo == 0 ? "Sessions this week" : "Sessions that week") {
                        ForEach(sessions) { workout in
                            LabeledContent {
                                Text(workout.startDay.start().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                    .monospacedDigit()
                            } label: {
                                Label(workout.title, systemImage: workout.activity.map { Format.activityIcon($0.type) } ?? "dumbbell")
                            }
                        }
                    }
                }
                Section {
                    if detail.contributions.isEmpty {
                        Text("Nothing loaded this tissue.").foregroundStyle(.secondary)
                    }
                    ForEach(detail.contributions, id: \.exercise) { item in
                        HStack {
                            Text(item.exercise)
                            if item.exercise == Ledger.walkingName { InfoButton(topic: .stepWeighting) }
                            Spacer()
                            Text("\(Int(item.dose.rounded())) · \(share(item.dose, of: detail.week))")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(weeksAgo == 0 ? "This week, by activity" : "That week, by activity")
                        InfoButton(topic: .activityLoad).textCase(nil)
                    }
                }
            }
            .navigationTitle("\(Format.side(choice.side)) \(name.lowercased())")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { InfoButton(topic: .effectiveReps) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func hero(_ detail: TissueDetail) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Int(detail.week.rounded()))")
                .font(.title.bold().monospacedDigit())
                .fontDesign(.rounded)
            Text(weeksAgo == 0 ? "effective reps, last 7 days" : "effective reps that week")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func ratio(_ detail: TissueDetail, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(ratioWords(detail)).font(.headline)
            Text(detail.usualWeek.map { "usual week \(Int($0.rounded()))" } ?? "Baseline still building")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// The sessions of the week whose exercises or activity loaded this tissue,
    /// newest first, so a number can be traced to the game or the workout.
    private func sessions(for detail: TissueDetail) -> [Workout] {
        let names = Set(detail.contributions.map { $0.exercise.lowercased() })
        guard !names.isEmpty else { return [] }
        let from = detail.weekEnding.adding(-6)
        let candidates = (model.workouts + [model.active].compactMap { $0 })
            .filter { $0.startDay >= from && $0.startDay <= detail.weekEnding }
        return candidates.filter { workout in
            if let load = model.activityLoad(for: workout) {
                let name = load.pattern.flatMap { model.library.pattern($0)?.name ?? $0 } ?? ""
                return names.contains(name.lowercased())
            }
            return model.sets(of: workout).contains { names.contains($0.exercise.lowercased()) }
        }
        .sorted { $0.start > $1.start }
    }

    private func ratioWords(_ detail: TissueDetail) -> String {
        if detail.week == 0 { return "no load" }
        guard let ratio = detail.ratio else { return detail.usualWeek == nil ? "Baseline still building" : "new" }
        return "\(Format.ratio(ratio)) usual"
    }

    private func share(_ dose: Double, of total: Double) -> String {
        total > 0 ? "\(Int((dose / total * 100).rounded()))%" : "–"
    }
}

/// Five weeks of dose, oldest on the left; the last is the week shown, in its
/// load colour. A dashed rule marks the usual week.
struct WeekChart: View {
    let weekly: [Double]
    let usual: Double?
    let ratio: Double?
    @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 120

    private func label(_ i: Int) -> String { i == weekly.count - 1 ? "This" : "−\(weekly.count - 1 - i)w" }

    var body: some View {
        Chart {
            ForEach(Array(weekly.enumerated()), id: \.offset) { i, value in
                let isShown = i == weekly.count - 1
                BarMark(x: .value("Week", label(i)), y: .value("Effective reps", value), width: .ratio(0.6))
                    .foregroundStyle(isShown ? (ratio.map { Palette.load($0) } ?? Color.accentColor) : Color.secondary.opacity(0.35))
                    .cornerRadius(3)
                    .annotation(position: .top, spacing: 2) {
                        Text("\(Int(value.rounded()))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(isShown ? "Week shown" : "\(weekly.count - 1 - i) weeks before")
                    .accessibilityValue("\(Int(value.rounded())) effective reps")
            }
            if let usual {
                RuleMark(y: .value("Usual week", usual))
                    .foregroundStyle(Color.primary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text("usual").font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Usual week")
                    .accessibilityValue("\(Int(usual.rounded())) effective reps")
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel().font(.caption2) }
        }
        .chartYScale(domain: 0...max(weekly.max() ?? 0, usual ?? 0, 1) * 1.25)
        .frame(height: height)
        .padding(.vertical, 4)
        .accessibilityIdentifier("week-chart")
    }
}

/// For an injured tissue: weight moved on each side in the sheet's week by the
/// sets that load the injury, in the person's unit. The same unit on both
/// sides, unlike effective reps, which follow each side's own usual weight.
struct WeightMovedSection: View {
    @Environment(AppModel.self) private var model
    let injury: Injury
    let weeksAgo: Int

    var body: some View {
        // The timeline ends today; the sheet's week is its first seven days.
        let days = model.timeline(for: injury, days: 7 * (weeksAgo + 1)).prefix(7)
        let unit = model.profile.unit
        let injured = days.reduce(0) { $0 + $1.volumeKg }
        let other: Double? = injury.side == .both ? nil : days.reduce(0) { $0 + ($1.otherVolumeKg ?? 0) }
        let unweighed = days.reduce(0) { $0 + $1.unweighedSets }
        Section {
            if injury.side == .both {
                LabeledContent("Both sides, injured", value: Format.weight(injured, unit, decimals: false))
            } else {
                let otherSide: Side = injury.side == .left ? .right : .left
                LabeledContent("\(Format.side(injury.side)), injured", value: Format.weight(injured, unit, decimals: false))
                LabeledContent(Format.side(otherSide), value: Format.weight(other ?? 0, unit, decimals: false))
            }
        } header: {
            HStack(spacing: 6) {
                Text(weeksAgo == 0 ? "Weight moved, last 7 days" : "Weight moved that week")
                InfoButton(topic: .weightMoved).textCase(nil)
            }
        } footer: {
            if unweighed > 0 {
                Text("\(Format.count(unweighed, "set")) with no known weight left out.")
            }
        }
    }
}
