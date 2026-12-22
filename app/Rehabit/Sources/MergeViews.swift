import Charts
import RehabitCore
import SwiftUI

/// A watch's recording and a logged workout that look like one session: what
/// each is, what becomes of every exercise the watch recorded, and the two answers.
struct MergeOfferSection: View {
    @Environment(AppModel.self) private var model
    @State private var offer: WatchMerge
    /// Asked for from a workout's menu: there is nothing to turn down.
    var chosenByHand = false
    var done: () -> Void = {}

    init(offer: WatchMerge, chosenByHand: Bool = false, done: @escaping () -> Void = {}) {
        _offer = State(initialValue: offer)
        self.chosenByHand = chosenByHand
        self.done = done
    }

    var body: some View {
        let source = WorkoutDetailView.source(offer.watch) ?? "Your watch"
        let watchSets = model.sets(of: offer.watch)
        Section {
            session("Logged in Rehabit", offer.logged, sets: model.sets(of: offer.logged).count)
            ForEach(offer.also) { session("Also logged in this time", $0, sets: model.sets(of: $0).count) }
            session("Recorded by \(source)", offer.watch, sets: watchSets.count)
        } header: {
            Text(Day(offer.logged.start).readable)
        } footer: {
            Text(offer.also.isEmpty
                 ? "Your sets, weights and pain stay as logged. The heart rate from \(source) is added, and the two count as one workout. You can separate them again."
                 : "Your sets, weights and pain stay as logged, and your workouts stay separate. Each gets the heart rate from its own time, and the \(source) recording is no longer counted by itself. You can separate it again.")
        }
        if !offer.items.isEmpty {
            Section("What \(source) recorded") {
                ForEach($offer.items) { $item in
                    itemRow($item, sets: watchSets.filter { item.setIDs.contains($0.id) })
                }
            }
        }
        Section {
            Button {
                merge()
            } label: {
                Label(offer.also.isEmpty ? "Merge into one workout" : "Merge the recording", systemImage: "arrow.triangle.merge").fontWeight(.semibold)
            }
            .accessibilityIdentifier("merge-confirm")
            if !chosenByHand {
                Button(offer.also.isEmpty ? "Keep as two workouts" : "Keep the recording separate") { model.keepApart(offer) }
                    .accessibilityIdentifier("merge-keep-apart")
            }
        }
    }

    private func merge() {
        let logged = offer.logged
        model.merge(offer)
        MacSync.shared.changed(model)
        // A session read before heart rates were kept has its file read again.
        if model.awaitsHeartRate(logged) {
            Task { await AutoRefresh.refresh(.garmin, model, interactive: true) }
        }
        done()
    }

    private func session(_ label: String, _ workout: Workout, sets: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(workout.title)
            Text("\(Format.span(workout)) · \(Format.count(sets, "set"))").font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func itemRow(_ item: Binding<MergeItem>, sets: [WorkoutSet]) -> some View {
        let value = item.wrappedValue
        return VStack(alignment: .leading, spacing: 4) {
            Text(value.exercise)
            Text(sets.map { Format.summary($0) }.filter { !$0.isEmpty }.joined(separator: ", "))
                .font(.footnote).foregroundStyle(.secondary)
            if let logged = value.loggedExercise {
                Text("You logged \(logged == value.exercise ? "it" : logged)\(sides(value.loggedSides))\(value.loggedIn.map { " in \($0)" } ?? "")")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Picker("In the merged workout", selection: item.choice) {
                if value.loggedExercise != nil { Text("Already logged").tag(MergeChoice.logged) }
                Text("Add as left side").tag(MergeChoice.add(.left))
                Text("Add as right side").tag(MergeChoice.add(.right))
                Text("Add as both sides").tag(MergeChoice.add(.both))
                Text("Leave out").tag(MergeChoice.leaveOut)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .padding(.leading, -12) // The menu's own inset, so its text lines up.
            .accessibilityLabel("\(value.exercise), in the merged workout")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func sides(_ sides: [Side]) -> String {
        guard sides.count == 1, let side = sides.first, side != .both else { return "" }
        return " on the \(Format.side(side).lowercased()) side"
    }
}

/// Merging asked for from a workout: pick which session, then look the merge over.
struct MergeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workout: Workout
    @State private var chosenID: String?

    var body: some View {
        let partners = model.mergePartners(for: workout)
        NavigationStack {
            List {
                if partners.count > 1 {
                    Section("Merge with") {
                        Picker("Merge with", selection: Binding(get: { chosenID ?? partners[0].id }, set: { chosenID = $0 })) {
                            ForEach(partners) { Text("\($0.title), \(Format.span($0))").tag($0.id) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                }
                if let partner = partners.first(where: { $0.id == chosenID }) ?? partners.first {
                    let watchFirst = AppModel.isFromWatch(workout)
                    let offer = model.mergeOffer(watch: watchFirst ? workout : partner, logged: watchFirst ? partner : workout)
                    // One row of a ForEach, so another choice starts with its own answers.
                    ForEach([offer]) { MergeOfferSection(offer: $0, chosenByHand: true) { dismiss() } }
                } else {
                    Text("No other session was recorded within three hours of this one.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Merge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// The heart rate recorded during a workout, second by second in the store and
/// as means over a few seconds here, with the sets the watch timed shaded.
struct HeartRateSection: View {
    @Environment(AppModel.self) private var model
    let workout: Workout

    var body: some View {
        let traces = model.heartTraces(for: workout)
        if !traces.isEmpty {
            Section("Heart rate") {
                ForEach(traces) { HeartRateChart(trace: $0) }
            }
        } else if model.awaitsHeartRate(workout) {
            Section("Heart rate") {
                Text("Arrives with the next Garmin refresh.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct HeartRateChart: View {
    let trace: HeartTrace
    private let points: [HeartTrace.Point]
    private let sets: [Span]
    private let range: ClosedRange<Double>
    @State private var selected: Date?

    private struct Span: Identifiable {
        let id: Int
        let start: Date
        let end: Date
    }

    init(trace: HeartTrace) {
        self.trace = trace
        points = trace.points()
        // Over ten minutes is a watch whose set button was not pressed, not a set.
        sets = trace.sets.filter { $0.seconds >= 3 && $0.seconds <= 600 }.enumerated().map {
            Span(id: $0.offset, start: trace.start.addingTimeInterval($0.element.start), end: trace.start.addingTimeInterval($0.element.end))
        }
        let values = points.map(\.bpm)
        range = ((values.min() ?? 60) - 5)...((values.max() ?? 160) + 5)
    }

    private var nearest: HeartTrace.Point? {
        selected.flatMap { at in points.min { abs($0.time.timeIntervalSince(at)) < abs($1.time.timeIntervalSince(at)) } }
    }

    var body: some View {
        let summary = trace.summary()
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let nearest {
                    Text("\(Int(nearest.bpm.rounded())) bpm at \(nearest.time.formatted(date: .omitted, time: .standard))")
                } else if let summary {
                    Text("\(Int(summary.average)) average, \(Int(summary.peak)) highest")
                }
            }
            .font(.subheadline.weight(.medium).monospacedDigit())
            .accessibilityIdentifier("heart-summary")
            Chart {
                ForEach(sets) { set in
                    RectangleMark(xStart: .value("Set start", set.start), xEnd: .value("Set end", set.end))
                        .foregroundStyle(Color.secondary.opacity(0.18))
                }
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.time), y: .value("Beats per minute", point.bpm),
                             series: .value("Stretch", point.stretch))
                        .foregroundStyle(Color.red)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
                if let nearest {
                    RuleMark(x: .value("Time", nearest.time)).foregroundStyle(Color.secondary.opacity(0.6))
                    PointMark(x: .value("Time", nearest.time), y: .value("Beats per minute", nearest.bpm))
                        .foregroundStyle(Color.red)
                }
            }
            .chartYScale(domain: range)
            .chartXSelection(value: $selected)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) {
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate over the workout")
            .accessibilityValue(summary.map { "\(Int($0.average)) beats per minute on average, \(Int($0.peak)) at the highest" } ?? "")
            .accessibilityIdentifier("heart-chart")
            if !sets.isEmpty {
                Text("Shaded: the \(Format.count(sets.count, "set")) the watch timed").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

extension Format {
    /// "9:05 to 9:50 AM", or the start alone when no end is known.
    static func span(_ workout: Workout) -> String {
        let start = workout.start.formatted(date: .omitted, time: .shortened)
        guard let end = workout.end, end.timeIntervalSince(workout.start) >= 60 else { return start }
        return "\(start) to \(end.formatted(date: .omitted, time: .shortened))"
    }
}
