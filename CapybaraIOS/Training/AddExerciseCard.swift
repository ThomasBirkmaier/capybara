import SwiftUI

/// "Add exercise" after the exercise cards of a day plan: the dashed add button (design
/// language §6, issue #956).
struct AddExerciseCard: View {
    let action: () -> Void

    var body: some View {
        CapyDashedButton(title: "Add exercise", systemImage: "plus", action: action)
    }
}
