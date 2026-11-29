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

/// The exercise cards of a finished or History-opened session (a live session shows
/// `TrainingNowView` since issue #565), as a plain, freely scrolling list (issue #806): every
/// card at full height and full opacity, no snapping, no focus. The session is read-only, so
/// nothing needs a focused card, and the former snap-card stack (one card at a time, the
/// others dimmed) braked the scroll's momentum and re-rendered the stack on every card
/// crossing, which never felt like iOS. `header` scrolls
/// with the cards. All persistence and session actions stay in `TrainingSessionScreen`; this
/// view only builds card content and forwards user intent via closures.
struct TrainingCardStack<Header: View>: View {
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

    /// Content above the cards that scrolls with them (the summary link and the finish stats).
    @ViewBuilder let header: () -> Header

    /// Delete set / skip / remove exercise, each waiting for its confirmation dialog.
    @State private var confirmations = TrainingConfirmationState()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header()
                LazyVStack(spacing: 14) {
                    ForEach(exercises) { exercise in
                        card(for: exercise, isFocused: true)
                            .disabled(isLocked)
                    }
                    if !isReadOnly {
                        AddExerciseCard { actions.addExercise() }
                            .disabled(isLocked)
                    }
                }
                .padding(.horizontal, CapyTheme.screenMargin)
                .padding(.bottom, CapyTheme.space20)
            }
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
