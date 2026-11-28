import RehabitCore
import SwiftUI
import UIKit

/// Drag the exercises of the workout in progress into a new order.
struct ReorderExercises: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.activeBlocks.map(\.exercise), id: \.self) { name in
                    Text(name)
                }
                .onMove { from, to in
                    guard let source = from.first else { return }
                    let name = model.activeBlocks[source].exercise
                    model.moveExercise(name, to: to > source ? to - 1 : to)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
