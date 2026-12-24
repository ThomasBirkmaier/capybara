import Foundation
import SwiftData

/// "Replace exercise…" and "Remove exercise" in the plan of a session (issue #1114). A session can
/// be opened, trained in part and then edited from its plan, so both follow the gym's rule
/// (`SessionLogStore.canReplace`): once a set is logged, the exercise stays as trained.
@MainActor
public enum PlanSlotEdit {
    /// Whether `slot` may be replaced or removed: not once a set is logged, nor while it is skipped
    /// or a deleted logged set can still be brought back, which the day's draft keeps beyond the
    /// session screen.
    public static func canChange(_ slot: PlannedExercise, drafts: SessionDraftStore = SessionDraftStore()) -> Bool {
        guard SessionLogStore.canReplace(slot) else { return false }
        guard let dayID = slot.day?.id, let draft = drafts.load(dayID: dayID) else { return true }
        return !draft.hasDeletedLoggedSet(exerciseID: slot.id)
    }

    /// Plans `selected` instead of the slot's exercise and saves. Returns whether it did.
    ///
    /// A substitute picked in the gym goes, so the new plan is what gets trained; so do the empty
    /// rows an opened session laid out for the old exercise (`materializeSets` lays them out anew).
    @discardableResult
    public static func replace(
        _ slot: PlannedExercise, with selected: Exercise, context: ModelContext,
        drafts: SessionDraftStore = SessionDraftStore()
    ) -> Bool {
        guard canChange(slot, drafts: drafts) else { return false }
        let rows = slot.loggedSets
        applyReplacement(slot, with: selected, context: context)
        if slot.plannedSets == 0, !rows.isEmpty {
            // An extra added in the gym plans no sets, so nothing would lay out its open row again.
            // Saved first: a delete reaches the slot's rows only on save.
            context.saveChanges()
            let open = LoggedSet()
            open.setIndex = 0
            open.exercise = slot
            context.insert(open)
        }
        context.saveChanges()
        return true
    }

    /// Plans `selected` in the slot and deletes its rows, which hold nothing recorded (the caller
    /// made sure), so the session lays them out anew for the new exercise and nothing of the old
    /// one counts as done (review 14). Shared with "Also apply to the coming weeks"
    /// (`PlanPropagation`). The caller saves.
    static func applyReplacement(_ slot: PlannedExercise, with selected: Exercise, context: ModelContext) {
        // A weight planned for a different load mode means nothing for the new exercise
        // (60 kg Lat Pulldown → "+60 kg" Pull-Up), so it doesn't carry over (#430).
        if let previous = slot.exercise, previous.load != selected.load { slot.clearPlannedWeights() }
        slot.exercise = selected
        slot.loggedExercise = nil
        slot.deletedExerciseMeasure = nil
        slot.seedTargets(for: selected)
        for row in slot.loggedSets { context.delete(row) }
    }

    /// Gives `slot` the set plan `plans` (`PlannedExercise.updateSetPlans`), and the rows a session
    /// opened before already laid out follow it (review 14): a planned 5×5 instead of 3×8 is five
    /// rows of five there too. A set already logged stays as it is and keeps its place in the
    /// plan; only the open rows around it are laid out anew. Nothing changes for rows of a day no
    /// longer planned (finished or skipped), of a set added in the gym, or of a slot not opened
    /// yet, whose rows `SessionLogStore.materializeSets` lays out on the first open. Saves when
    /// it changed rows; the caller saves the plan.
    public static func updateSetPlans(_ slot: PlannedExercise, to plans: [SetPlan], context: ModelContext) {
        slot.updateSetPlans(plans)
        alignOpenRows(of: slot, context: context)
    }

    /// The open rows of an opened session's slot laid out again from its plan, see
    /// `updateSetPlans`.
    static func alignOpenRows(of slot: PlannedExercise, context: ModelContext) {
        let rows = slot.sortedLoggedSets
        guard !rows.isEmpty, slot.plannedSets > 0, slot.status != .skipped,
              (slot.day?.status ?? .planned) == .planned else { return }
        let logged = rows.filter(\.holdsRecordedValue)
        let taken = Set(logged.map(\.planIndex))
        let prefillsReps = SessionLogStore.prefillsPlannedReps(slot)
        let plans = slot.resolvedSetPlans
        let wanted = plans.indices.filter { !taken.contains($0) }
        // An open row keeps its id while its place is still planned, so values the athlete
        // staged on it stay; only the difference is laid out or taken away.
        var kept: [Int: LoggedSet] = [:]
        var surplus: [LoggedSet] = []
        for row in rows where !row.holdsRecordedValue {
            if wanted.contains(row.planIndex), kept[row.planIndex] == nil {
                kept[row.planIndex] = row
            } else {
                surplus.append(row)
            }
        }
        let missing = wanted.filter { kept[$0] == nil }
        let staleReps = kept.contains { place, row in row.reps != (prefillsReps ? plans[place].reps : 0) }
        guard !surplus.isEmpty || !missing.isEmpty || staleReps else { return }
        for row in surplus { context.delete(row) }
        for (place, row) in kept { row.reps = prefillsReps ? plans[place].reps : 0 }
        var fresh: [LoggedSet] = []
        for place in missing {
            let row = LoggedSet()
            row.reps = prefillsReps ? plans[place].reps : 0
            row.planSetIndex = place
            row.exercise = slot
            context.insert(row)
            fresh.append(row)
        }
        let ordered = (logged + Array(kept.values) + fresh)
            .sorted { ($0.planIndex, $0.setIndex) < ($1.planIndex, $1.setIndex) }
        for (index, row) in ordered.enumerated() {
            let place = row.planIndex
            row.setIndex = index
            row.planSetIndex = place == index ? nil : place
        }
        context.saveChanges()
    }

    /// Deletes the slot and saves. Returns whether it did.
    @discardableResult
    public static func remove(
        _ slot: PlannedExercise, context: ModelContext, drafts: SessionDraftStore = SessionDraftStore()
    ) -> Bool {
        guard canChange(slot, drafts: drafts) else { return false }
        context.delete(slot)
        context.saveChanges()
        return true
    }
}
