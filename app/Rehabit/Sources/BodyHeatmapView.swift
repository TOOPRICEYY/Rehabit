import Charts
import RehabitCore
import SwiftUI
import UIKit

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

/// Where a figure sits in its view: points per figure unit, and the top left corner.
struct FigureFrame {
    let scale: CGFloat
    let origin: CGPoint

    /// The box around a path (on either half), in view points.
    func rect(of path: BodyPath, mirrored: Bool) -> CGRect {
        let box = path.bounds
        let minX = mirrored ? BodyMap.size.width - box.maxX : box.minX
        let s = Double(scale)
        return CGRect(x: Double(origin.x) + minX * s, y: Double(origin.y) + box.minY * s,
                      width: (box.maxX - box.minX) * s, height: (box.maxY - box.minY) * s)
    }
}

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
                let frame = FigureFrame(scale: scale,
                                        origin: CGPoint(x: (geometry.size.width - BodyMap.size.width * scale) / 2, y: 0))
                let regions = BodyMap.regions(view)
                ZStack(alignment: .topLeading) {
                    backdrop(frame)
                    // Tendons come last in the list, so their larger tap targets sit on top.
                    ForEach(Array(regions.enumerated()), id: \.offset) { _, region in
                        regionView(region, viewerLeft: true, frame: frame)
                        regionView(region, viewerLeft: false, frame: frame)
                    }
                    injuryMarks(regions, frame: frame)
                    sideMarks(frame)
                }
            }
            .aspectRatio(BodyMap.size.width / BodyMap.size.height, contentMode: .fit)
        }
        .frame(maxWidth: 260)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(view == .front ? "Front of the body" : "Back of the body")
    }

    /// The body itself, and the lines that finish the drawing where no tissue is mapped.
    private func backdrop(_ frame: FigureFrame) -> some View {
        ZStack(alignment: .topLeading) {
            FigureShape(path: BodyMap.silhouette, frame: frame).fill(FigureColor.body)
            ForEach(Array(BodyMap.details(view).enumerated()), id: \.offset) { _, detail in
                ForEach([false, true], id: \.self) { mirrored in
                    let shape = FigureShape(path: detail.path, mirrored: mirrored, frame: frame)
                    if detail.isFilled {
                        shape.fill(FigureColor.detail)
                    } else {
                        shape.stroke(FigureColor.line, style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func regionView(_ region: BodyRegion, viewerLeft: Bool, frame: FigureFrame) -> some View {
        let side = view.side(onViewerLeft: viewerLeft)
        // The view is the size of what a tap lands on, so VoiceOver frames the muscle and not the whole figure.
        let box = frame.rect(of: region.hit, mirrored: !viewerLeft)
        let local = FigureFrame(scale: frame.scale, origin: CGPoint(x: frame.origin.x - box.minX, y: frame.origin.y - box.minY))
        let shape = FigureShape(path: region.outline, mirrored: !viewerLeft, frame: local)
        let week = load.week(region.tissue, side: side)
        let level = HeatLevel(week, reading: reading, maxWeek: load.maxWeek)
        let hurt = load.isInjured(region.tissue, side: side)
        return ZStack(alignment: .topLeading) {
            switch level {
            case .empty:
                shape.fill(FigureColor.panel)
            case .unknown:
                // Loaded, with too short a record for a usual week: plain grey, not the "new" hatch.
                shape.fill(HeatColor.loadedFill)
            case .new:
                shape.fill(HeatColor.newFill)
                Stripes().stroke(HeatColor.newStripe, lineWidth: 1).clipShape(shape)
            case .value(let v):
                shape.fill(HeatColor.color(v, reading: reading))
            }
            // The parts of a muscle, drawn as breaks in its colour.
            ForEach(Array(region.creases.enumerated()), id: \.offset) { _, crease in
                FigureShape(path: crease, mirrored: !viewerLeft, frame: local)
                    .stroke(FigureColor.body, lineWidth: max(0.5, 0.9 * frame.scale))
                    .clipShape(shape)
            }
            if region.isTendon {
                shape.stroke(FigureColor.tendonLine, lineWidth: 1)
            }
        }
        .frame(width: box.width, height: box.height, alignment: .topLeading)
        .contentShape(FigureShape(path: region.hit, mirrored: !viewerLeft, frame: local))
        .onTapGesture { onSelect(TissueSide(tissue: region.tissue, side: side)) }
        .accessibilityElement()
        .accessibilityLabel(label(region.tissue, side: side, injured: hurt))
        .accessibilityValue(value(week))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onSelect(TissueSide(tissue: region.tissue, side: side)) }
        .offset(x: box.minX, y: box.minY)
    }

    /// The injured outline, over every fill so a neighbour never covers half of it.
    private func injuryMarks(_ regions: [BodyRegion], frame: FigureFrame) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(regions.enumerated()), id: \.offset) { _, region in
                ForEach([true, false], id: \.self) { viewerLeft in
                    if load.isInjured(region.tissue, side: view.side(onViewerLeft: viewerLeft)) {
                        let shape = FigureShape(path: region.outline, mirrored: !viewerLeft, frame: frame)
                        shape.stroke(Color(.systemGroupedBackground), style: StrokeStyle(lineWidth: 3.4, lineJoin: .round))
                        shape.stroke(Palette.injury, style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: [3.6, 2.2]))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// L and R printed on each figure, on the half that side is drawn on.
    private func sideMarks(_ frame: FigureFrame) -> some View {
        ForEach([true, false], id: \.self) { viewerLeft in
            Text(view.side(onViewerLeft: viewerLeft) == .left ? "L" : "R")
                .font(.caption2.weight(.bold))
                .fontDesign(.rounded)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondary)
                .position(x: frame.origin.x + CGFloat(viewerLeft ? 16 : BodyMap.size.width - 16) * frame.scale, y: 30 * frame.scale)
                .allowsHitTesting(false)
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

/// A path from the body map, in view points; `mirrored` draws it on the other half.
struct FigureShape: Shape {
    let path: BodyPath
    var mirrored = false
    let frame: FigureFrame

    func path(in _: CGRect) -> Path {
        let s = Double(frame.scale), x0 = Double(frame.origin.x), y0 = Double(frame.origin.y)
        func point(_ p: BodyPoint) -> CGPoint {
            CGPoint(x: x0 + (mirrored ? BodyMap.size.width - p.x : p.x) * s, y: y0 + p.y * s)
        }
        var out = Path()
        for element in path.elements {
            switch element {
            case .move(let p): out.move(to: point(p))
            case .line(let p): out.addLine(to: point(p))
            case .curve(let p, let c1, let c2): out.addCurve(to: point(p), control1: point(c1), control2: point(c2))
            case .close: out.closeSubpath()
            }
        }
        return out
    }
}

/// Diagonal hatching, the mark for a tissue with no usual week to compare with.
struct Stripes: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let gap: CGFloat = 3.2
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

/// A colour as red, green and blue from 0 to 255, so two can be mixed.
struct RGB: Sendable {
    let r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

    func mixed(with other: RGB, _ k: Double) -> RGB {
        RGB(r + (other.r - r) * k, g + (other.g - g) * k, b + (other.b - b) * k)
    }
    var uiColor: UIColor { UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }

    /// One colour in light mode and another in dark.
    static func dynamic(light: RGB, dark: RGB) -> Color {
        Color(uiColor: UIColor(dynamicProvider: { $0.userInterfaceStyle == .dark ? dark.uiColor : light.uiColor }))
    }
}

/// The figure's own greys. Solid, so the gaps between muscles and the lines
/// inside them are exactly the body's colour.
enum FigureColor {
    static let bodyRGB = (light: RGB(210, 213, 221), dark: RGB(48, 49, 55))
    static let panelRGB = (light: RGB(252, 252, 254), dark: RGB(67, 68, 75))
    /// The silhouette: head, hands, feet and the gaps between muscles.
    static let body = RGB.dynamic(light: bodyRGB.light, dark: bodyRGB.dark)
    /// A muscle with no load: a lighter panel, so an empty body still reads as a finished drawing.
    static let panel = RGB.dynamic(light: panelRGB.light, dark: panelRGB.dark)
    /// Shapes and lines with no tissue behind them (kneecap, shin, collarbone): barely off the body's colour.
    static let detail = RGB.dynamic(light: RGB(222, 225, 231), dark: RGB(57, 58, 64))
    static let line = RGB.dynamic(light: RGB(191, 195, 205), dark: RGB(74, 75, 83))
    static let tendonLine = RGB.dynamic(light: RGB(145, 151, 163), dark: RGB(124, 126, 136))
}

enum HeatColor {
    /// Versus usual, in five stops half a step apart: blue under usual, grey
    /// at usual, orange over. The grey is darker than an empty panel in light
    /// mode and lighter in dark, so "about usual" never reads as "no load".
    static let scale = (
        light: [RGB(41, 115, 219), RGB(118, 160, 226), RGB(188, 192, 201), RGB(240, 174, 104), RGB(240, 124, 20)],
        dark: [RGB(56, 130, 235), RGB(92, 134, 200), RGB(128, 131, 141), RGB(206, 142, 84), RGB(250, 136, 30)])
    /// This week: one hue, faint to strong.
    static let week = (light: RGB(0, 153, 173), dark: RGB(20, 178, 198))
    /// Loaded with nothing to compare with: a neutral grey hatch (purple means injury).
    static let newFill = FigureColor.panel
    static let newStripe = RGB.dynamic(light: RGB(142, 142, 147), dark: RGB(154, 154, 160))
    /// Loaded, with no usual week to compare with yet.
    static let loadedFill = RGB.dynamic(light: RGB(180, 184, 193), dark: RGB(110, 112, 121))

    static func color(_ value: Double, reading: HeatReading) -> Color {
        switch reading {
        case .thisWeek:
            // Even the lightest load stays visible against an empty panel.
            let k = 0.25 + 0.75 * max(0, min(1, value))
            return RGB.dynamic(light: FigureColor.panelRGB.light.mixed(with: week.light, k),
                               dark: FigureColor.panelRGB.dark.mixed(with: week.dark, k))
        case .versusUsual:
            let x = (max(-1, min(1, value)) + 1) * 2
            let i = min(3, Int(x)), k = x - Double(i)
            return RGB.dynamic(light: scale.light[i].mixed(with: scale.light[i + 1], k),
                               dark: scale.dark[i].mixed(with: scale.dark[i + 1], k))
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
            Capsule().fill(FigureColor.panel).overlay(Capsule().stroke(FigureColor.body, lineWidth: 1.5))
        }
        if reading == .versusUsual {
            if hasNew {
                swatch("new") {
                    ZStack {
                        Capsule().fill(HeatColor.newFill)
                        Stripes().stroke(HeatColor.newStripe, lineWidth: 1).clipShape(Capsule())
                        Capsule().stroke(FigureColor.body, lineWidth: 1.5)
                    }
                }
            }
            if hasUnknown || !compared {
                swatch("No usual week yet") { Capsule().fill(HeatColor.loadedFill) }
            }
        }
        swatch("injured") {
            Capsule().stroke(Palette.injury, style: StrokeStyle(lineWidth: 2, dash: [3.6, 2.2]))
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
