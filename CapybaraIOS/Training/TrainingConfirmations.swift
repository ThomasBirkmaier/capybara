import SwiftUI
import CapybaraTraining

/// The destructive exercise and set actions waiting for their confirmation dialog, shared by the
/// card stack and the live training view (issue #565).
struct TrainingConfirmationState {
    /// A set the athlete asked to delete.
    var deletion: PendingSetDeletion?
    /// Issue #415: an exercise "Skip exercise" tapped. "Undo skip" needs no confirmation
    /// (non-destructive) and calls `actions.unskipExercise` directly.
    var skip: PlannedExercise?
    /// Issue #422: an empty gym-added exercise "Remove exercise" tapped.
    var removal: PendingExerciseRemoval?
}

struct PendingSetDeletion {
    let set: LoggedSet
    let exercise: PlannedExercise
}

/// Holds the name captured up front: the dialog re-renders while it dismisses, after the model
/// is already deleted.
struct PendingExerciseRemoval {
    let exercise: PlannedExercise
    let name: String
}

extension View {
    /// "Delete set?", "Skip …?" and "Remove exercise?" — three `.confirmationDialog`s on one
    /// view, which the app already relies on elsewhere: only the one whose binding is true ever
    /// presents.
    func trainingConfirmations(
        _ state: Binding<TrainingConfirmationState>, actions: TrainingCardStackActions
    ) -> some View {
        modifier(TrainingConfirmationsModifier(state: state, actions: actions))
    }
}

private struct TrainingConfirmationsModifier: ViewModifier {
    @Binding var state: TrainingConfirmationState
    let actions: TrainingCardStackActions

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Delete set?",
                isPresented: Binding(
                    get: { state.deletion != nil },
                    set: { if !$0 { state.deletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: state.deletion
            ) { deletion in
                Button("Delete", role: .destructive) {
                    CapyHaptics.play(.deleteConfirmed)
                    actions.deleteSet(deletion.set, deletion.exercise)
                }
            }
            // The title depends on the pending exercise's name, so it uses the `Text`-based
            // title overload (a `LocalizedStringKey` title can't be computed per item).
            .confirmationDialog(
                skipDialogTitle,
                isPresented: Binding(
                    get: { state.skip != nil },
                    set: { if !$0 { state.skip = nil } }
                ),
                titleVisibility: .visible,
                presenting: state.skip
            ) { exercise in
                Button("Skip exercise", role: .destructive) {
                    actions.skipExercise(exercise)
                }
            } message: { _ in
                Text("Sets you've already logged are kept. You can undo this from the exercise menu.")
            }
            .confirmationDialog(
                "Remove exercise?",
                isPresented: Binding(
                    get: { state.removal != nil },
                    set: { if !$0 { state.removal = nil } }
                ),
                titleVisibility: .visible,
                presenting: state.removal
            ) { removal in
                Button("Remove exercise", role: .destructive) {
                    CapyHaptics.play(.deleteConfirmed)
                    state.removal = nil
                    actions.removeExercise(removal.exercise)
                }
            } message: { removal in
                Text("“\(removal.name)” was added in this session and has no logged sets yet.")
            }
    }

    private var skipDialogTitle: Text {
        Text("Skip \(state.skip?.displayName ?? String(localized: "exercise"))?")
    }
}
