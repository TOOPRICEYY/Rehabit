import RehabitCore
import SwiftUI
import UIKit

/// Picks the exercises to do back to back with this one.
struct SupersetPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let exercise: String
    @State private var chosen: Set<String> = []

    var body: some View {
        NavigationStack {
            List(model.activeBlocks.map(\.exercise).filter { $0 != exercise }, id: \.self) { name in
                Button {
                    if chosen.contains(name) { chosen.remove(name) } else { chosen.insert(name) }
                } label: {
                    HStack {
                        Text(name).foregroundStyle(.primary)
                        Spacer()
                        if chosen.contains(name) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
            }
            .navigationTitle("Superset with \(exercise)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let order = model.activeBlocks.map(\.exercise).filter { $0 == exercise || chosen.contains($0) }
                        model.setSuperset(order)
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .onAppear { chosen = Set((model.superset(of: exercise) ?? []).filter { $0 != exercise }) }
        }
        .presentationDetents([.medium, .large])
    }
}
