import SwiftUI
import CapybaraTraining

/// One exercise's all-time progress (issue #431) on the Progress tab: `ExerciseHistoryView` in a
/// scroll view on the app background, with the pencil to its editor (issue #1011). A main lift's
/// page is `ProgressLiftScreen`.
struct ExerciseHistoryScreen: View {
    let exercise: Exercise
    /// Issue #1011: opens the exercise's editor; nil shows no pencil.
    var onEdit: (() -> Void)?

    var body: some View {
        // A pushed screen can outlive its model by one render when the exercise is deleted
        // elsewhere — never touch a deleted @Model (same guard as `ProgressLiftScreen`).
        if exercise.isDeleted {
            Color.clear
        } else {
            ScrollView {
                VStack(spacing: 20) {
                    ExerciseHistoryView(exercise: exercise)
                }
                .padding(CapyTheme.space20)
            }
            .background(CapyTheme.background)
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .exerciseEditButton(onEdit)
        }
    }
}

extension View {
    /// Issue #1011: the pencil in an exercise page's bar that opens the exercise's editor, so a
    /// wrong kind, load or muscle split is fixed where it shows instead of in Settings.
    @ViewBuilder
    func exerciseEditButton(_ onEdit: (() -> Void)?) -> some View {
        if let onEdit {
            toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onEdit) {
                        Label("Edit exercise", systemImage: "pencil")
                    }
                }
            }
        } else {
            self
        }
    }
}
