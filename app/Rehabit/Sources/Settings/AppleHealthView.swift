import RehabitCore
import SwiftUI

/// Apple Health: Connect the first time, then its status and Refresh now.
/// Workouts and heart rate need a second permission, asked only from its own row.
struct AppleHealthView: View {
    @Environment(AppModel.self) private var model
    @State private var log = RefreshLog.shared
    /// Nil until checked; true while Apple would still show the sheet for workouts and heart rate.
    @State private var sessionsNeedPermission: Bool?

    var body: some View {
        let running = log.running.contains(.health)
        Form {
            Section {
                TimelineView(.everyMinute) { context in
                    StatusLine(status: ConnectionStatus.health(log, now: context.date), font: .body)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("health-status")
                }
                if log.healthConnected, let result = log.lastResult[.health] {
                    Text(result).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("health-result")
                }
                if log.healthConnected {
                    Button(running ? "Refreshing…" : "Refresh now") {
                        Task {
                            await AutoRefresh.refresh(.health, model, interactive: true)
                            await check()
                        }
                    }
                    .disabled(running)
                } else {
                    Button("Connect") {
                        Task {
                            await AutoRefresh.connectHealth(model)
                            await check()
                        }
                    }
                    .disabled(running)
                }
            } footer: {
                Text("Reads HRV, resting heart rate, sleep, steps and weight; writes nothing. The first read covers 90 days, later ones back to the last refresh.")
            }
            if log.healthConnected {
                Section {
                    if sessionsNeedPermission == true {
                        Button {
                            Task {
                                await AutoRefresh.allowHealthSessions(model)
                                await check()
                            }
                        } label: {
                            Label("Allow workouts and heart rate", systemImage: "heart.text.square")
                        }
                        .disabled(running)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(stepWeighting)
                            .accessibilityIdentifier("step-weighting")
                        Spacer(minLength: 8)
                        InfoButton(topic: .stepWeighting)
                    }
                } header: {
                    Text("Workouts and heart rate")
                }
            }
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .task { await check() }
    }

    /// "Step weighting: waiting for permission", or "last ran today, 14 days".
    private var stepWeighting: String {
        if sessionsNeedPermission != false { return "Step weighting: waiting for permission" }
        guard let ran = log.stepWeighting else { return "Step weighting: not run yet" }
        let calendar = Calendar.current
        let when = calendar.isDateInToday(ran.date) ? "today"
            : calendar.isDateInYesterday(ran.date) ? "yesterday"
            : ran.date.formatted(.dateTime.day().month(.abbreviated))
        return "Step weighting: last ran \(when), \(Format.count(ran.days, "day"))"
    }

    private func check() async {
        guard HealthKitSource.isAvailable else { sessionsNeedPermission = nil; return }
        sessionsNeedPermission = await HealthKitSource().needsPermission(for: HealthKitSource.activityTypes)
    }
}
