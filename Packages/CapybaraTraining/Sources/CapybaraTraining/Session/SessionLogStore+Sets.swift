import Foundation
import SwiftData

/// Set-row and exercise mutations that don't touch completion state: delete/undo, "+ Set",
/// substitution, gym-added extras, and skipping a whole exercise (issue #415). See
/// `SessionLogStore.swift` for materialization/completion and day lifecycle.
extension SessionLogStore {

    /// Drop the set (mid-session volume reduction), re-index the rest — swipe-left on the
    /// active row, touch-and-hold menu on the others. A snapshot goes onto the exercise's undo
    /// stack so the card's undo button can restore it.
    ///
    /// The remaining rows are computed BEFORE the delete (filtered by identity) rather than by
    /// re-reading `exercise.sortedLoggedSets` afterwards: `ModelContext.delete` only updates the
    /// inverse relationship array once the context is saved, so a post-delete read would still
    /// include the just-deleted row until the trailing `saveChanges()` — reindexing off it would
    /// silently skip a slot.
    public func deleteSet(_ set: LoggedSet, exercise: PlannedExercise, in ctx: SessionContext) {
        model.recordDeleted(set, exerciseID: exercise.id)
        model.clearPending(for: set.id)
        model.targetWeights[set.id] = nil
        let remaining = exercise.sortedLoggedSets.filter { $0.id != set.id }
        ctx.context.delete(set)
        // Each row keeps its place in the plan while the numbers close up, so the back-off set
        // keeps the back-off plan after the top set before it went (review 17).
        for row in remaining where row.planSetIndex == nil { row.planSetIndex = row.setIndex }
        Self.reindex(remaining)
        // Reindexing changes the surviving sets' setIndex — the previous-week memo's match key
        // into last week — so their cached values would be off by one row.
        model.clearPreviousWeekSets()
        ctx.context.saveChanges()
    }

    /// Undo button: re-create the most recently deleted set at its original position, including
    /// its pending (uncommitted) values. The new row gets a fresh id — fine, since nothing keys
    /// on `LoggedSet.id` across saves.
    ///
    /// `ctx.context.insert(set)` happens BEFORE reading `exercise.sortedLoggedSets` — unlike
    /// `deleteSet`'s delete, an insert IS synchronously visible in the inverse relationship array
    /// pre-save, so this ordering is safe. The `.filter { $0.id != set.id }` below is defensive
    /// (keeps `set` out of `ordered` so the explicit `.insert(set, at:)` is the only place it's
    /// placed), not a workaround for relationship staleness.
    public func undoDeleteSet(for exercise: PlannedExercise, in ctx: SessionContext) {
        guard let snapshot = model.popDeleted(exerciseID: exercise.id) else { return }
        let set = LoggedSet()
        set.reps = snapshot.reps
        set.weight = snapshot.weight
        set.rpe = snapshot.rpe
        set.durationSeconds = snapshot.durationSeconds
        set.completedAt = snapshot.completedAt
        set.planSetIndex = snapshot.planSetIndex
        set.exercise = exercise
        ctx.context.insert(set)
        var ordered = exercise.sortedLoggedSets.filter { $0.id != set.id }
        ordered.insert(set, at: min(snapshot.setIndex, ordered.count))
        Self.reindex(ordered)
        // Re-inserting mid-list reindexes the rows after it — same setIndex shift as in
        // `deleteSet`, so the previous-week memo must be dropped here too.
        model.clearPreviousWeekSets()
        if let pendingValues = snapshot.pending {
            model.pending[set.id] = pendingValues
        }
        if snapshot.wasTouched {
            model.touched.insert(set.id)
        }
        if let target = snapshot.targetWeight {
            model.targetWeights[set.id] = target
        }
        ctx.context.saveChanges()
    }

    /// "+ Set": the new row inherits the previous set's effective values (persisted values when
    /// completed, else its pending ones) — as pending only, the model row stays weight 0.
    /// Gym-added exercises also carry the previous row's target forward (per-set copy — later edits
    /// never touch other rows).
    public func addSet(to exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext) {
        let existing = exercise.sortedLoggedSets
        let set = LoggedSet()
        set.setIndex = (existing.last?.setIndex ?? -1) + 1
        // After a deleted set the rows' places in the plan run ahead of their numbers; the new row
        // takes the place after the last one, so it never borrows a planned set's values.
        let place = (existing.map(\.planIndex).max() ?? -1) + 1
        if place != set.setIndex { set.planSetIndex = place }
        // Pre-fill `reps` EXCEPT when the exercise is bodyweight-reps-targeted: there, reps is the
        // field `isSkipped` gates on (mirroring `materializeSets`) — pre-filling it would render
        // the fresh row as already performed before the athlete does anything.
        if Self.prefillsPlannedReps(exercise) {
            set.reps = existing.last?.reps ?? exercise.plannedReps
        }
        set.exercise = exercise
        ctx.context.insert(set)
        if let previous = existing.last {
            model.pending[set.id] = inheritedValues(from: previous, exercise: exercise, day: day, in: ctx)
            model.touched.insert(set.id)
            if exercise.plannedSets == 0,
               let target = model.targetWeight(for: previous, exercise: exercise) {
                model.targetWeights[set.id] = target
            }
        }
        ctx.context.saveChanges()
    }

    private func inheritedValues(
        from previous: LoggedSet, exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext
    ) -> TrainingSessionModel.PendingSet {
        var values = effectiveValues(for: previous, exercise: exercise, day: day, in: ctx)
        if TrainingSessionModel.isCompleted(previous) {
            // A bodyweight + weight row carries "+0" forward too (issue #430): 0 is a deliberate
            // "bodyweight only" value there, not "unset".
            if previous.weight > 0 || exercise.effectiveExercise?.load == .bodyweightPlus {
                values.weight = previous.weight
            }
            values.reps = previous.reps
            if let rpe = previous.rpe { values.rpe = rpe }
            if exercise.effectiveExercise?.target == .time, let duration = previous.durationSeconds {
                values.durationSeconds = duration
            }
        }
        return values
    }

    // MARK: - Exercise actions

    /// Whether any set of `exercise` holds a recorded value (`LoggedSet.holdsRecordedValue`).
    /// Deliberately not the value-derived `TrainingSessionModel.isCompleted`, which stale
    /// pre-filled reps get wrong (issue #422). The undo stack is checked by the callers through
    /// `TrainingSessionModel.hasDeletedLoggedSet`.
    public static func hasLoggedSet(_ exercise: PlannedExercise) -> Bool {
        exercise.loggedSets.contains(where: \.holdsRecordedValue)
    }

    /// Issue #422: "Replace exercise…" applies only until the first set is logged, and not to a
    /// skipped exercise (its menu offers only "Undo skip").
    public static func canReplace(_ exercise: PlannedExercise) -> Bool {
        exercise.status != .skipped && !hasLoggedSet(exercise)
    }

    /// Issue #422: "Remove exercise" applies only to an exercise added during the session (a
    /// log-only extra, `plannedSets == 0`) that has no logged set yet. Planned exercises never:
    /// their "not today" path is Skip, which keeps plan adherence honest.
    public static func canRemoveExtra(_ exercise: PlannedExercise) -> Bool {
        exercise.plannedSets == 0 && !hasLoggedSet(exercise)
    }

    /// Swaps the performed exercise and rebuilds the set rows for it (issue #422). The old rows
    /// were pre-filled for the old exercise's axis, so a swap to a bodyweight-reps exercise made
    /// them read as performed. No-op once a set is logged (`canReplace`), so a stale UI can't
    /// throw logged work away — nor while a deleted logged set waits on the undo stack, which
    /// this would clear. Picking the planned exercise again clears the substitution. Returns
    /// whether it replaced anything.
    @discardableResult
    public func applySubstitution(
        _ selected: Exercise, to exercise: PlannedExercise, in ctx: SessionContext
    ) -> Bool {
        guard Self.canReplace(exercise), !model.hasDeletedLoggedSet(exerciseID: exercise.id) else { return false }
        exercise.loggedExercise = (selected.id == exercise.exercise?.id) ? nil : selected
        exercise.deletedExerciseMeasure = nil
        // None of these rows is logged (gate above), so deleting them loses nothing.
        let stale = exercise.loggedSets
        for set in stale {
            forgetSessionState(of: set)
            ctx.context.delete(set)
        }
        model.deleted[exercise.id] = nil
        // Save before inserting: a delete only reaches the inverse `loggedSets` array on save,
        // while an insert is visible right away, so the fresh rows must not mix with the old.
        ctx.context.saveChanges()
        if exercise.plannedSets > 0 {
            insertPlannedRows(for: exercise, in: ctx)
        } else {
            // A log-only extra starts again with its single open row, like `addExtra`.
            let set = LoggedSet()
            set.setIndex = 0
            set.exercise = exercise
            ctx.context.insert(set)
        }
        // A substitution changes `effectiveExercise`, so any cached "previous week" comparisons
        // for this exercise's sets are now comparing against the wrong exercise's history.
        model.clearPreviousWeekSets()
        ctx.context.saveChanges()
        return true
    }

    /// Issue #422: undoes an accidental "Add exercise" — deletes the empty extra (its rows
    /// cascade). Refuses a planned exercise or one with a logged set (`canRemoveExtra`).
    /// Returns whether it removed anything; the caller retargets its scroll/expand ids.
    @discardableResult
    public func removeExtra(_ exercise: PlannedExercise, in ctx: SessionContext) -> Bool {
        guard Self.canRemoveExtra(exercise), !model.hasDeletedLoggedSet(exerciseID: exercise.id) else {
            return false
        }
        for set in exercise.loggedSets { forgetSessionState(of: set) }
        model.deleted[exercise.id] = nil
        ctx.context.delete(exercise)
        ctx.context.saveChanges()
        return true
    }

    /// Drops the session-scoped per-set state keyed by a row that is about to go away.
    private func forgetSessionState(of set: LoggedSet) {
        model.clearPending(for: set.id)
        model.targetWeights[set.id] = nil
    }

    /// Log-only extra (plan targets stay 0).
    @discardableResult
    public func addExtra(_ selected: Exercise, to day: TrainingDay, in ctx: SessionContext) -> PlannedExercise {
        let extra = PlannedExercise()
        extra.exercise = selected
        extra.sortOrder = (day.sortedExercises.last?.sortOrder ?? -1) + 1
        extra.day = day
        ctx.context.insert(extra)
        let set = LoggedSet()
        set.setIndex = 0
        set.exercise = extra
        ctx.context.insert(set)
        ctx.context.saveChanges()
        return extra
    }

    /// Issue #415: skip a whole exercise from the gear menu instead of zeroing its sets one by
    /// one. Non-destructive and reversible — mirrors the day-level `skip`: already-logged
    /// `LoggedSet` rows, `plannedSets`, and any pending values are left untouched, only
    /// `status` moves to `.skipped`. Idempotent — a second call on an already-skipped exercise
    /// writes nothing (no redundant save) but still returns a freshly computed outcome, so a
    /// stale UI re-tap behaves exactly like the first tap.
    public func skipExercise(
        _ exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext
    ) -> CompletionOutcome {
        if exercise.status != .skipped {
            exercise.status = .skipped
            ctx.context.saveChanges()
        }
        return CompletionOutcome(
            didReactivate: false, newRecord: nil,
            advanceToExerciseId: advanceTarget(after: exercise, day: day),
            shouldAutoFinishDay: day.status == .planned && TrainingSessionModel.isFullyLogged(day)
        )
    }

    /// Reverses `skipExercise` — back to `.planned`. Sets/pending values are already untouched by
    /// the skip, so there is nothing else to restore.
    public func unskipExercise(_ exercise: PlannedExercise, in ctx: SessionContext) {
        guard exercise.status != .planned else { return }
        exercise.status = .planned
        ctx.context.saveChanges()
    }
}
