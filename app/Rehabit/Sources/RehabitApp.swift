import Combine
import Observation
import RehabitCore
import SwiftUI
import UIKit

@main
struct RehabitApp: App {
    @State private var model = RehabitApp.makeModel()

    var body: some Scene {
        WindowGroup {
            if let model {
                RootView().environment(model)
                    #if DEBUG
                    // Screenshots in dark mode: the simulator's own setting is not always honoured in tests.
                    .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-demo-dark") ? .dark : nil)
                    #endif
            } else {
                ContentUnavailableView("Storage could not be opened", systemImage: "exclamationmark.triangle",
                                       description: Text("Rehabit could not open its database on this device."))
            }
        }
    }

    /// The database lives in Application Support, which is backed up with the phone.
    private static func makeModel() -> AppModel? {
        #if DEBUG
        if let demo = DemoData.modelIfRequested() { return demo }
        #endif
        let manager = FileManager.default
        guard let folder = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true),
              let store = try? Store(path: folder.appendingPathComponent("rehabit.sqlite").path)
        else { return nil }
        return AppModel(store: store)
    }
}

enum AppTab: Hashable { case today, train, rehab, body }

/// Four tabs: Today (what to do and know now), Train (sessions, routines,
/// history), Rehab (injuries and their plans) and Body (load and recovery).
/// Settings opens as a sheet. A workout in progress sits above the tab bar.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = AppTab.today
    @State private var router = NotificationRouter.shared
    @State private var live = LiveWorkoutCoordinator()
    @State private var showingSettings = false
    private let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.horizon", value: AppTab.today) { TodayView() }
                .badge(model.checkInRound.count)
            Tab("Train", systemImage: "dumbbell", value: AppTab.train) { TrainView() }
            Tab("Rehab", systemImage: "bandage", value: AppTab.rehab) { InjuriesView() }
            Tab("Body", systemImage: "figure.arms.open", value: AppTab.body) { LoadView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: model.active != nil) {
            LiveAccessory()
        }
        .environment(live)
        .environment(\.openSettings, { showingSettings = true })
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } } }
            }
        }
        .fullScreenCover(isPresented: $live.isPresented, onDismiss: { live.liveScreenGone() }) {
            ActiveWorkoutView { _ in live.closed() }
                .environment(live)
        }
        .sheet(item: $live.reviewing) { workout in
            SessionDoneSheet(workout: workout)
        }
        .confirmationDialog("A workout is in progress", isPresented: Binding(
            get: { live.blockedStart != nil }, set: { if !$0 { live.blockedStart = nil } }),
            titleVisibility: .visible, presenting: live.blockedStart) { pending in
            Button("Resume it") { live.blockedStart = nil; live.resume() }
            Button("Discard it and start", role: .destructive) { live.discardAndStart(pending) }
        }
        .onAppear { live.attach(model) }
        // A pain question comes due because time passes, not because data
        // changes, so the lists are worked out again each minute and whenever
        // the app returns to the front.
        .onReceive(minute) { _ in model.refreshClock() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.refreshClock()
                MacSync.shared.checkInbox(model)
                AutoRefresh.runIfDue(model)
            }
        }
        // Reminders follow the questions still to come: answering one, deleting
        // a workout or resolving an injury withdraws its reminders.
        .onChange(of: model.reminderRounds.map(\.id)) { _, _ in
            Reminders.sync(model.reminderRounds)
        }
        .onChange(of: router.opened) { _, _ in tab = .today }
        // Records changed: leave a fresh export for the Mac a few seconds later.
        .onChange(of: model.revision) { _, _ in MacSync.shared.changed(model) }
        .onAppear {
            NotificationRouter.shared.install()
            Reminders.sync(model.reminderRounds)
            MacSync.shared.checkInbox(model)
            AutoRefresh.runIfDue(model)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demo-inbox") {
                MacSync.shared.offer(DemoData.inbox, model: model)
            }
            #endif
        }
    }
}

/// Opens the Settings sheet, from a profile button on Today or Train.
private struct OpenSettingsKey: EnvironmentKey { static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    var openSettings: () -> Void {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }
}

/// The profile button that opens Settings.
struct SettingsButton: View {
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Button(action: openSettings) { Image(systemName: "person.crop.circle") }
            .accessibilityLabel("Settings")
    }
}

/// The workout in progress, above the tab bar: its name, time and rest. Tap to open it.
struct LiveAccessory: View {
    @Environment(AppModel.self) private var model
    @Environment(LiveWorkoutCoordinator.self) private var live

    var body: some View {
        Button { live.resume() } label: {
            HStack(spacing: 10) {
                Image(systemName: "dumbbell.fill").foregroundStyle(Color.accentColor)
                if let active = model.active {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let rest = model.rest.map { max(0, Int($0.endsAt.timeIntervalSince(context.date))) }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(active.title == "Workout" ? "Workout in progress" : active.title)
                                .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            Text(Format.elapsed(context.date.timeIntervalSince(active.start))
                                 + (rest.map { $0 > 0 ? " · Rest \(Format.elapsed(TimeInterval($0)))" : "" } ?? ""))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("Resume workout")
        .accessibilityHint("Opens the workout in progress")
        .accessibilityIdentifier("live-accessory")
    }
}

enum Format {
    // MARK: Activities from a watch (runs, rides, walks): sessions with no sets

    /// Miles for someone who lifts in pounds, kilometres otherwise.
    static func distance(_ meters: Double, unit: WeightUnit) -> String {
        let value = unit == .lb ? meters / 1609.344 : meters / 1000
        return String(format: value >= 100 ? "%.0f %@" : "%.2f %@", value, unit == .lb ? "mi" : "km")
    }

    /// 31 min, 1 h 05 min.
    static func duration(minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m >= 60 ? String(format: "%d h %02d min", m / 60, m % 60) : "\(m) min"
    }

    /// "Running · 5.01 km · 31 min".
    static func activityLine(_ activity: ActivitySummary, minutes: Double?, unit: WeightUnit) -> String {
        var parts = [activity.name]
        if let d = activity.distanceMeters { parts.append(distance(d, unit: unit)) }
        if let minutes, minutes >= 1 { parts.append(duration(minutes: minutes)) }
        return parts.joined(separator: " · ")
    }

    /// Time per mile or kilometre, for kinds measured that way.
    static func pace(_ activity: ActivitySummary, minutes: Double?, unit: WeightUnit) -> String? {
        let paced = ["run", "walk", "hik"].contains { activity.type.contains($0) }
        guard paced, let d = activity.distanceMeters, d > 0, let minutes, minutes > 0 else { return nil }
        let per = minutes / (unit == .lb ? d / 1609.344 : d / 1000)
        let seconds = Int((per * 60).rounded())
        return String(format: "%d:%02d per %@", seconds / 60, seconds % 60, unit == .lb ? "mile" : "km")
    }

    static func activityIcon(_ type: String) -> String {
        let t = type.lowercased()
        if t.contains("run") { return "figure.run" }
        if t.contains("hik") { return "figure.hiking" }
        if t.contains("walk") { return "figure.walk" }
        if t.contains("cycl") || t.contains("bik") { return "figure.outdoor.cycle" }
        if t.contains("swim") { return "figure.pool.swim" }
        if t.contains("yoga") { return "figure.yoga" }
        if t.contains("pilates") { return "figure.pilates" }
        if t.contains("row") { return "figure.rower" }
        if t.contains("elliptical") { return "figure.elliptical" }
        if t.contains("stair") { return "figure.stair.stepper" }
        if t.contains("ski") || t.contains("snowboard") { return "figure.skiing.downhill" }
        if t.contains("pickleball") { return "figure.pickleball" }
        if t.contains("tennis") || t.contains("padel") { return "figure.tennis" }
        return "figure.mixed.cardio"
    }

    /// 12.5 stays 12.5 and 20.0 becomes 20.
    static func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        guard abs(value) < 1e9 else { return String(format: "%.0f", value) }
        if value == value.rounded() { return String(Int(value)) }
        // Up to two decimals, so 12.25 is not shown as 12.3.
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    static func side(_ side: Side) -> String {
        switch side {
        case .left: return "Left"
        case .right: return "Right"
        case .both: return "Both"
        }
    }

    static func moment(_ moment: PainCheckMoment) -> String { moment.label }

    static func summary(_ set: WorkoutSet) -> String {
        var parts: [String] = []
        if set.convention == .bodyweight {
            parts.append("body weight")
        } else if let load = set.loadValue {
            let suffix = set.convention == .perHand ? " per hand" : set.convention == .bodyweightPlus ? " added"
                : set.convention == .bodyweightMinus ? " assistance" : ""
            parts.append("\(number(load)) \(set.loadUnit.rawValue)\(suffix)")
        }
        if set.kind == .hold {
            parts.append(set.holdSeconds == nil ? "hold" : "\(number(set.holdSeconds)) s hold")
        } else if set.reps != nil {
            parts.append("\(number(set.reps)) reps")
        }
        if set.isWarmup { parts.append("warm-up") }
        if let pain = set.pain { parts.append("pain \(number(pain))") }
        return parts.joined(separator: " · ")
    }

    static let painSteps: [Double] = stride(from: 0.0, through: 10.0, by: 0.5).map { $0 }

    /// "15 × 10", "BW × 12", "20 × 30 s": a set in the fewest characters.
    static func short(_ set: WorkoutSet) -> String {
        let load = set.convention == .bodyweight ? "BW" : (set.loadValue.map { number($0) } ?? "–")
        let count = set.kind == .hold ? "\(set.holdSeconds.map { number($0) } ?? "–") s" : (set.reps.map { number($0) } ?? "–")
        return "\(load) × \(count)"
    }

    /// 0:42, 3:05, 1:02:10.
    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Green when low, through yellow and orange, to red from 7.
    static func painColor(_ pain: Double?) -> Color {
        guard let pain else { return .secondary }
        switch pain {
        case ..<2.5: return .green
        case ..<5: return Color(red: 0.85, green: 0.65, blue: 0.0)
        case ..<7: return .orange
        default: return .red
        }
    }
}

/// A number field that saves what is typed as it is typed. The system's
/// number-formatting field only hands its value over when the keyboard's
/// Return key is pressed, and the number pad has no Return key, so a typed
/// value could be lost by tapping "Add set" or "Finish".
struct NumberField: View {
    let title: String
    @Binding var value: Double?
    var width: CGFloat = 64
    var decimal = true
    /// What − and + do for this field while it is being typed in; shown above the keys.
    var step: StepAction?
    /// A name other views can ask to focus (FieldFocus.request), for Next and for
    /// "enter reps first".
    var fieldID: String?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text)
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .textFieldStyle(.roundedBorder)
            .frame(width: width)
            .focused($focused)
            .onAppear { text = Format.number(value) }
            .onChange(of: text) { _, typed in
                // Only typing changes the number. Showing a rounded value (45.36 for
                // an exact 45.359237) must never write the rounding back.
                guard focused else { return }
                let clean = Self.parse(typed)
                if clean != value { value = clean }
            }
            .onChange(of: value) { _, changed in
                // A change from elsewhere (a stepper, the linked side) shows even while
                // typing; one that only echoes what was typed leaves the text alone.
                if !focused || Self.parse(text) != changed {
                    text = Format.number(changed)
                    // After − or +, typing a number replaces the stepped one, not appends to it.
                    if focused, !text.isEmpty {
                        DispatchQueue.main.async {
                            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                        }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: FieldFocus.note)) { note in
                if let fieldID, note.object as? String == fieldID { focused = true }
            }
            .onChange(of: focused) { _, now in
                if now {
                    StepTarget.shared.current = step
                    // Typing replaces the number rather than adding to it.
                    if !text.isEmpty {
                        DispatchQueue.main.async {
                            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
                        }
                    }
                }
                else if StepTarget.shared.current?.id == step?.id { StepTarget.shared.current = nil }
            }
    }

    static func parse(_ typed: String) -> Double? {
        let parsed = Double(typed.replacingOccurrences(of: ",", with: "."))
        return parsed.flatMap { $0.isFinite && $0 >= 0 && $0 < 100_000 ? $0 : nil }
    }
}

/// − and + for the number being typed in, shown in the bar above the keys,
/// where a thumb already is.
struct StepAction: Identifiable {
    let id: String
    /// "5 lb", "1 rep", "5 s".
    let label: String
    let minus: () -> Void
    let plus: () -> Void
    /// The field Next moves to (weight to reps, reps to the next set's weight); nil closes the keys.
    var next: String? = nil
}

/// Asks the number field with this id to take the keyboard.
enum FieldFocus {
    static let note = Notification.Name("RehabitFocusField")
    static func request(_ id: String) {
        DispatchQueue.main.async { NotificationCenter.default.post(name: note, object: id) }
    }
}

@Observable
final class StepTarget {
    static let shared = StepTarget()
    var current: StepAction?
}

extension View {
    /// The bar above number pads: − and + for the focused number when it has a
    /// step, and Done.
    func keyboardStepBar() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if let step = StepTarget.shared.current {
                    Button { step.minus() } label: { Image(systemName: "minus").frame(width: 44, height: 36) }
                        .accessibilityLabel("Minus \(step.label)")
                    Text(step.label).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Button { step.plus() } label: { Image(systemName: "plus").frame(width: 44, height: 36) }
                        .accessibilityLabel("Plus \(step.label)")
                }
                Spacer()
                if let next = StepTarget.shared.current?.next {
                    Button("Next") { FieldFocus.request(next) }
                }
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
                .fontWeight(.semibold)
            }
        }
    }

    /// A Done button above number pads, which have no key of their own to close them.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
        }
    }
}

/// A pain slider with no value until it is touched, so an untouched slider
/// cannot be saved as "no pain".
struct PainSlider: View {
    @Binding var pain: Double?

    var body: some View {
        HStack {
            Text("Pain")
            Slider(value: Binding(get: { pain ?? 0 }, set: { pain = $0 }), in: 0...10, step: 0.5)
            Text(pain == nil ? "–" : Format.number(pain)).monospacedDigit().frame(width: 36)
        }
    }
}
