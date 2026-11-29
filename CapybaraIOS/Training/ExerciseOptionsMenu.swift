import SwiftUI
import CapybaraTraining

/// "Replace exercise…" while the exercise may still be swapped (issue #422: only until the first
/// set is logged; hidden, not disabled, afterwards), and which exercise it was swapped for.
/// Shared by the card's name menu, its options menu and the live training view (issue #565).
struct ExerciseSubstitutionItems: View {
    let exercise: PlannedExercise
    let model: TrainingSessionModel
    let substitute: () -> Void

    var body: some View {
        if SessionLogStore.canReplace(exercise) && !model.hasDeletedLoggedSet(exerciseID: exercise.id) {
            Button(action: substitute) {
                Label("Replace exercise…", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        if exercise.loggedExercise != nil {
            Text("Substituted: \(exercise.loggedExercise?.name ?? "")")
        }
    }
}

/// The exercise actions (issue #270), shared by the card's options menu and the live training
/// view's exercise menu (issue #565). A skipped exercise offers just "Undo skip"; otherwise
/// replace, add set, (undo delete), skip (hidden once fully logged — nothing left to skip) and
/// remove (only an empty gym-added exercise, issue #422). Both lead with "Exercise statistics"
/// (issue #426), read-only and so offered whatever the exercise's state. Destructive entries
/// call closures the host confirms first.
struct ExerciseOptionsMenuItems: View {
    let exercise: PlannedExercise
    let model: TrainingSessionModel
    let actions: ExerciseCardActions
    /// The live view has no footer row for "Undo delete", so it lives in this menu there.
    var includesUndoDelete = false

    var body: some View {
        Button(action: actions.showStatistics) {
            Label("Exercise statistics", systemImage: "chart.xyaxis.line")
        }
        if exercise.status == .skipped {
            Button(action: actions.unskip) {
                Label("Undo skip", systemImage: "arrow.uturn.backward")
            }
        } else {
            ExerciseSubstitutionItems(exercise: exercise, model: model, substitute: actions.substitute)
            Button(action: actions.addSet) {
                Label("Add set", systemImage: "plus")
            }
            if includesUndoDelete && model.hasDeleted(exerciseID: exercise.id) {
                Button(action: actions.undoDelete) {
                    Label("Undo delete", systemImage: "arrow.uturn.backward")
                }
            }
            if !TrainingSessionModel.isExerciseDone(exercise) {
                Button(role: .destructive, action: actions.skip) {
                    Label("Skip exercise", systemImage: "forward.end")
                }
            }
            if SessionLogStore.canRemoveExtra(exercise) && !model.hasDeletedLoggedSet(exerciseID: exercise.id) {
                Button(role: .destructive, action: actions.remove) {
                    Label("Remove exercise", systemImage: "trash")
                }
            }
        }
    }
}
