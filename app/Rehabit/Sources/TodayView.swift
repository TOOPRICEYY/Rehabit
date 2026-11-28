import RehabitCore
import SwiftUI

/// The front door: what to do and know today. Filled in by the Today build.
struct TodayView: View {
    var body: some View {
        NavigationStack {
            ScrollView { Text("Today") }
                .navigationTitle("Today")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton() } }
        }
    }
}
