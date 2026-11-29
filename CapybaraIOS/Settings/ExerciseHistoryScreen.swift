import SwiftUI
import CapybaraTraining

/// One exercise's all-time progress (issue #431), pushed from the exercise editor's "All-time
/// history" row: `ExerciseHistoryView` in a scroll view on the app background.
struct ExerciseHistoryScreen: View {
    let exercise: Exercise

    var body: some View {
        // A pushed screen can outlive its model by one render when the exercise is deleted
        // elsewhere — never touch a deleted @Model (same guard as `OneRepMaxHistoryScreen`).
        if exercise.isDeleted {
            Color.clear
        } else {
            ScrollView {
                VStack(spacing: 20) {
                    ExerciseHistoryView(exercise: exercise)
                }
                .padding(20)
            }
            .background(CapyTheme.background)
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
