import SwiftUI
import CapybaraTraining

/// Forwarded closures for the training card stack — see `TrainingCardStack`'s matching doc
/// comments for what each does.
struct TrainingCardStackActions {
    /// Opens the set-logging half sheet for this set (swipe-right / context-menu "Complete set").
    let openLog: (LoggedSet, PlannedExercise) -> Void
    /// Re-activates a completed set for re-logging (context-menu "Reopen set").
    let reopen: (LoggedSet, PlannedExercise) -> Void
    let deleteSet: (LoggedSet, PlannedExercise) -> Void
    let addSet: (PlannedExercise) -> Void
    let undoDelete: (PlannedExercise) -> Void
    let substitute: (PlannedExercise) -> Void
    let addExercise: () -> Void
    /// ▶︎ on the active `.time` row: starts the hold AND opens the log sheet.
    let startHoldAndLog: (LoggedSet, PlannedExercise) -> Void
    /// Issue #415: skip a whole exercise — the stack confirms before calling this.
    let skipExercise: (PlannedExercise) -> Void
    /// Issue #415: reverse a skip — no confirmation, non-destructive.
    let unskipExercise: (PlannedExercise) -> Void
    /// Issue #426: opens the exercise's statistics sheet from the card's gear menu.
    let showStatistics: (PlannedExercise) -> Void
    /// Issue #422: removes an empty gym-added exercise — the stack confirms before calling this.
    let removeExercise: (PlannedExercise) -> Void
    /// Issue #508: a tap on an open set (log as shown, or open the sheet when it can't).
    let quickLog: (LoggedSet, PlannedExercise) -> Void
    /// Issue #508: a tap on a logged set (edit it without reopening).
    let edit: (LoggedSet, PlannedExercise) -> Void
}

/// The scrollable exercise-card stack of a finished or History-opened session (a live session
/// shows `TrainingNowView` since issue #565). Scroll/snap/focus plumbing lives in
/// the shared `SnapCardStack`; all persistence and session actions stay in
/// `TrainingSessionScreen`, and this view only builds card content and forwards user intent
/// via closures.
struct TrainingCardStack: View {
    let day: TrainingDay
    /// The exercises to show, already resolved through `CompletedExerciseVisibility` by
    /// `TrainingSessionScreen` (issue #391) — a live session hides fully-logged exercises here
    /// unless revealed; a read-only session always resolves to the full list.
    let exercises: [PlannedExercise]
    let model: TrainingSessionModel
    let isReadOnly: Bool
    /// Issue #268: the session hasn't been started yet — every card and the trailing controls are
    /// `.disabled`, but the stack itself stays scrollable so the athlete can preview the day's
    /// exercises before pressing Start.
    let isLocked: Bool
    /// The athlete's preferred display unit — see `SetRowView.unit`.
    let unit: UnitSystem
    @Binding var scrolledExerciseID: UUID?

    /// Exercise-level suggestion range (card header/caption).
    let suggestion: (PlannedExercise, Date) -> WeightSuggestion.Range?
    /// Per-set suggestion range (top set/backoff plans give each row its own range).
    let suggestionForSet: (PlannedExercise, LoggedSet, Date) -> WeightSuggestion.Range?

    let actions: TrainingCardStackActions
    /// Issue #508: one card style. A finished exercise folds to its header line (these ids);
    /// a tap on that line opens it again. Owned by `TrainingSessionScreen`.
    let collapsedIDs: Set<UUID>
    /// Folds or unfolds a finished exercise's card.
    let onToggleExpand: (PlannedExercise) -> Void

    /// The athlete's global weight step (kg), for the cards' day-form hint (issue #511).
    var weightStepKg: Double?

    /// Delete set / skip / remove exercise, each waiting for its confirmation dialog.
    @State private var confirmations = TrainingConfirmationState()

    var body: some View {
        SnapCardStack(
            items: exercises,
            scrolledID: $scrolledExerciseID,
            isReadOnly: isReadOnly,
            // Hold-and-drag reorder (issue #267) belonged to the live stack; the live view
            // (issue #565) switches freely instead, so this stack never reorders.
            reorder: nil
        ) { exercise, isFocused in
            card(for: exercise, isFocused: isFocused)
                .disabled(isLocked)
        } trailing: {
            VStack(spacing: 14) {
                AddExerciseCard { actions.addExercise() }
            }
            .disabled(isLocked)
        }
        .trainingConfirmations($confirmations, actions: actions)
    }

    // MARK: - Cards

    private func card(for exercise: PlannedExercise, isFocused: Bool) -> some View {
        let isCollapsed = collapsedIDs.contains(exercise.id)
        return ExerciseCardView(
            exercise: exercise,
            model: model,
            suggestion: suggestion(exercise, day.date),
            suggestionFor: { set in suggestionForSet(exercise, set, day.date) },
            unit: unit,
            isFocused: isFocused,
            canUndoDelete: model.hasDeleted(exerciseID: exercise.id),
            isReadOnly: isReadOnly,
            actions: ExerciseCardActions(
                openLog: { set in actions.openLog(set, exercise) },
                reopen: { set in actions.reopen(set, exercise) },
                deleteSet: { set, isFullSwipe in
                    if isFullSwipe {
                        actions.deleteSet(set, exercise)
                    } else {
                        confirmations.deletion = PendingSetDeletion(set: set, exercise: exercise)
                    }
                },
                addSet: { actions.addSet(exercise) },
                undoDelete: { actions.undoDelete(exercise) },
                substitute: { actions.substitute(exercise) },
                startHoldAndLog: { set in actions.startHoldAndLog(set, exercise) },
                skip: { confirmations.skip = exercise },
                unskip: { actions.unskipExercise(exercise) },
                showStatistics: { actions.showStatistics(exercise) },
                remove: {
                    confirmations.removal = PendingExerciseRemoval(
                        exercise: exercise, name: exercise.displayName ?? ""
                    )
                },
                quickLog: { set in actions.quickLog(set, exercise) },
                edit: { set in actions.edit(set, exercise) }
            ),
            isCollapsed: isCollapsed,
            // Only a finished exercise folds, so only it carries the fold/unfold tap.
            onToggleExpand: TrainingSessionModel.isExerciseDone(exercise) ? { onToggleExpand(exercise) } : nil,
            weightStepKg: weightStepKg
        )
    }
}
