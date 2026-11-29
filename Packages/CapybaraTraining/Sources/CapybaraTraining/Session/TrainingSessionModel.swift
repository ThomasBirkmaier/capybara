import Foundation
import Observation

/// UI state of one live training session. Holds the *pending* (not yet committed) set values
/// — the model rows keep `weight = 0` until the athlete completes a set (swipe-right), so
/// pre-filled defaults never leak into tonnage/statistics and the core rule
/// "performed ⟺ the exercise's measured value > 0" (weight when loaded, duration for `.time`,
/// else reps — so a bodyweight + weight set with +0 is performed) stays untouched (see
/// LoggedSet.completedAt). SwiftData access
/// stays in the screen/store; this type only derives and buffers.
@Observable @MainActor
public final class TrainingSessionModel {

    nonisolated public struct PendingSet: Equatable, Codable, Sendable {
        public var weight: Double?
        public var reps: Int
        public var rpe: Double
        public var durationSeconds: Double?

        public init(weight: Double?, reps: Int, rpe: Double, durationSeconds: Double? = nil) {
            self.weight = weight
            self.reps = reps
            self.rpe = rpe
            self.durationSeconds = durationSeconds
        }
    }

    /// Pending values per `LoggedSet.id` — populated lazily from the plan defaults on first
    /// interaction (or display of the active set), discarded on completion.
    public var pending: [UUID: PendingSet] = [:]

    /// Sets whose pending values the athlete explicitly adjusted (they display even when the
    /// set is not the active one; untouched future sets show "—").
    public var touched: Set<UUID> = []

    /// Main-lift exercise ids already offered a "new 1RM?" prompt this session — so a strong set
    /// prompts at most once per exercise per workout, never on every subsequent set.
    public var oneRMPrompted: Set<UUID> = []

    /// The pending-duration fallback for `.time` sets whose plan carries no duration and whose
    /// exercise has no performed hold yet (issue #523: the exercise's last hold comes first); a
    /// plan-level duration always wins (see `defaults(for:exercise:suggestion:plannedWeight:)`).
    public var defaultHoldSeconds: Double = Exercise.fallbackHoldSeconds

    /// Planned exercises (`PlannedExercise.id`) whose day-form suggestion (issue #511) is settled
    /// for this screen: answered now, or restored from `PlannedExercise.dailyFormDecision`
    /// after a relaunch (issue #543).
    public var dailyFormResolved: Set<UUID> = []

    public init() {}

    // MARK: - Display rules

    /// View-layer completion: an explicit check-off OR a value-carrying set (rows that carry a
    /// value without a `completedAt` stamp — e.g. seeded/demo data — render completed/dimmed,
    /// re-activatable here).
    public static func isCompleted(_ set: LoggedSet) -> Bool {
        set.completedAt != nil || !set.isSkipped
    }

    /// The set the athlete works on next: lowest open row.
    public static func activeSet(in exercise: PlannedExercise) -> LoggedSet? {
        exercise.sortedLoggedSets.first { !isCompleted($0) }
    }

    public static func isExerciseDone(_ exercise: PlannedExercise) -> Bool {
        let sets = exercise.loggedSets
        return !sets.isEmpty && sets.allSatisfy { isCompleted($0) }
    }

    /// Issue #415: the session-flow predicate — an exercise no longer blocks progress once it is
    /// either fully logged OR explicitly skipped. Distinct from `isExerciseDone`, which stays
    /// "fully logged" only (still used for the #391 completed-exercise visibility, which a
    /// skipped card is deliberately exempt from).
    public static func isExerciseResolved(_ exercise: PlannedExercise) -> Bool {
        exercise.status == .skipped || isExerciseDone(exercise)
    }

    /// "Set x of y" of one exercise, shown top-right on its (focused) card.
    public static func setProgress(for exercise: PlannedExercise) -> (current: Int, total: Int)? {
        let sets = exercise.sortedLoggedSets
        guard !sets.isEmpty else { return nil }
        let completed = sets.count { isCompleted($0) }
        return (current: min(completed + 1, sets.count), total: sets.count)
    }

    /// The 1-based position of `set` among its exercise's rows, and the row count: what the log
    /// sheet titles "Set 2 of 3". Unlike `setProgress` (the next open row) it names the row the
    /// sheet is open for, which since tap-to-edit (issue #508) can be a logged row or any open one.
    public static func position(of set: LoggedSet, in exercise: PlannedExercise) -> (current: Int, total: Int)? {
        let sets = exercise.sortedLoggedSets
        guard let index = sets.firstIndex(where: { $0.id == set.id }) else { return nil }
        return (current: index + 1, total: sets.count)
    }

    /// Completed/total set counts for the compact card's progress chip (issue #298). Distinct from
    /// `setProgress`, whose `current` is the NEXT open row (completed + 1, clamped) — the chip wants
    /// how many are actually done. Falls back to `0/plannedSets` when no `LoggedSet`s are
    /// materialized yet (e.g. a card first shown before Start), so the chip reads "0/n" from the
    /// plan rather than vanishing. A gym-added exercise with no plan and no sets reads "0/0".
    public static func completedSetProgress(for exercise: PlannedExercise) -> (completed: Int, total: Int) {
        let sets = exercise.sortedLoggedSets
        guard !sets.isEmpty else { return (completed: 0, total: max(exercise.plannedSets, 0)) }
        let completed = sets.count { isCompleted($0) }
        return (completed: completed, total: sets.count)
    }

    /// True when any of the day's exercises still has an open (not completed) set — gates the
    /// "Finish workout?" confirmation vs. finishing straight away. Issue #415: a skipped
    /// exercise's own rows never count as open — skipping it takes it out of the way of session
    /// flow, even if some of its rows were never logged.
    public static func hasOpenSets(_ day: TrainingDay) -> Bool {
        day.sortedExercises.contains { exercise in
            exercise.status != .skipped
                && exercise.sortedLoggedSets.contains { !isCompleted($0) }
        }
    }

    /// True when the day has no open sets left (per `hasOpenSets`, so a skipped exercise's open
    /// rows never block this) AND at least one set was actually performed (`!isSkipped`, i.e. its
    /// measured value > 0) anywhere on the day — including an already-logged row on an exercise
    /// that was later skipped. This is the issue #43 auto-finish trigger: completing the day's
    /// last open set (in any order, across any exercise), or skipping the day's last still-open
    /// exercise, flips this from false to true. The performed-guard keeps an all-zero session
    /// (e.g. a single bodyweight set checked off with 0 reps — "completed" but never performed, or
    /// every exercise skipped with nothing logged) from auto-finishing itself; an empty day (no
    /// logged sets yet) is likewise false.
    public static func isFullyLogged(_ day: TrainingDay) -> Bool {
        guard !hasOpenSets(day) else { return false }
        let sets = day.sortedExercises.flatMap(\.sortedLoggedSets)
        return sets.contains { !$0.isSkipped }
    }

    // MARK: - Pending access

    public func pendingValues(
        for set: LoggedSet, exercise: PlannedExercise, suggestion: WeightSuggestion.Range?
    ) -> PendingSet {
        pending[set.id] ?? defaults(
            for: set, exercise: exercise, suggestion: suggestion,
            plannedWeight: targetWeight(for: set, exercise: exercise)
        )
    }

    /// Weight = this row's target weight (an explicit target always beats the computed range,
    /// else mid of the target range), reps = planned reps, RPE = target RPE clamped into the
    /// RPE table's range (8 when the plan has none) — all read from THIS row's set plan. Duration
    /// falls back to the exercise's last hold, else `defaultHoldSeconds`, only for `.time`-targeted
    /// exercises whose plan carries no duration — never for `.reps` (that would pollute reps sets, since `complete` writes
    /// `set.durationSeconds = values.durationSeconds` unconditionally).
    private func defaults(
        for set: LoggedSet, exercise: PlannedExercise, suggestion: WeightSuggestion.Range?,
        plannedWeight: Double?
    ) -> PendingSet {
        let plan = exercise.plan(forSet: set.setIndex)
        let isTimeTargeted = (exercise.effectiveExercise?.target ?? .reps) == .time
        return PendingSet(
            weight: plannedWeight ?? suggestion?.mid,
            reps: set.reps > 0 ? set.reps : plan.reps,
            rpe: plan.rpe > 0
                ? min(max(plan.rpe, RPETable.minRPE), RPETable.maxRPE)
                : 8,
            durationSeconds: plan.durationSeconds
                ?? (isTimeTargeted ? lastHold(for: exercise) ?? defaultHoldSeconds : nil)
        )
    }

    /// Memo of `Exercise.lastHoldSeconds(excludingDay:)` per planned exercise, together with the
    /// performed exercise it was computed for, so a substitution recomputes it. The scan walks
    /// the exercise's whole history, and every hold row reads it while rendering.
    /// `@ObservationIgnored` for the same reason as `previousWeekSets`: it is written during body
    /// evaluation.
    @ObservationIgnored
    private var lastHolds: [UUID: (exerciseID: UUID?, seconds: Double?)] = [:]

    public func stepWeight(
        _ delta: Int, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?, stepKg: Double
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.weight = Self.steppedWeight(from: values.weight ?? 0, delta: delta, stepKg: stepKg)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Steps a weight along the plate grid (multiples of `stepKg`, anchored at 0 — the same grid
    /// `WeightSuggestion.rounded` uses). An off-grid value — e.g. an exact figure typed via the
    /// keypad — snaps onto the grid in the swipe direction on the first step (10.75 with a 2.5
    /// step → up 12.5, down 10), so you always land on a loadable weight. On-grid values move by
    /// whole steps, unchanged.
    nonisolated public static func steppedWeight(from current: Double, delta: Int, stepKg: Double) -> Double {
        guard delta != 0 else { return current }
        guard stepKg > 0 else { return max(0, current + Double(delta) * stepKg) }
        let epsilon = 1e-9
        let index = current / stepKg
        // Up snaps down to the grid point at/below current, down snaps up to the one at/above,
        // then the delta carries on by whole steps from there.
        let base = delta > 0 ? (index + epsilon).rounded(.down) : (index - epsilon).rounded(.up)
        return max(0, (base + Double(delta)) * stepKg)
    }

    /// Sets the pending weight to an exact value — the touch-and-hold keypad path for machines
    /// whose increments don't match the configured step. Clamped ≥ 0 and rounded to 2 decimals.
    public func setWeight(
        _ weight: Double, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.weight = max(0, (weight * 100).rounded() / 100)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Takes a day-form suggestion (issue #511): stages its weight on every still-open set it
    /// covers — the session's pending values only, never the plan — retires the hint and records
    /// the answer on the exercise (issue #543; the caller saves). Sets the athlete adjusted by
    /// hand (`touched`) keep their own value.
    /// `suggestion` resolves each set's own planned range, as for any other pending edit.
    public func applyDailyForm(
        _ dailyForm: DailyForm.Suggestion, exercise: PlannedExercise,
        suggestion: (LoggedSet) -> WeightSuggestion.Range?
    ) {
        stageDailyForm(dailyForm, exercise: exercise, suggestion: suggestion)
        exercise.dailyFormDecision = .accepted
    }

    /// Dismisses the day-form hint for `exercise` and records it (issue #543; the caller saves).
    public func dismissDailyForm(for exercise: PlannedExercise) {
        dailyFormResolved.insert(exercise.id)
        exercise.dailyFormDecision = .dismissed
    }

    /// Issue #543: after a relaunch, brings back an answer given earlier — pending values live
    /// only in memory, so a taken suggestion is re-derived from the logged first set (the same
    /// inputs give the same weights) and staged again; a dismissed one just stays hidden.
    /// Runs once per exercise per screen; does nothing while the suggestion is unanswered.
    public func restoreDailyForm(
        for exercise: PlannedExercise, stepKg: Double, curves: LoadCurves = .standard,
        plannedWeight: (LoggedSet) -> Double?,
        suggestion: (LoggedSet) -> WeightSuggestion.Range?
    ) {
        guard let decision = exercise.dailyFormDecision,
              !dailyFormResolved.contains(exercise.id) else { return }
        dailyFormResolved.insert(exercise.id)
        guard decision == .accepted,
              let dailyForm = DailyForm.suggestion(
                  for: exercise, stepKg: stepKg, excluding: touched, curves: curves, plannedWeight: plannedWeight
              )
        else { return }
        stageDailyForm(dailyForm, exercise: exercise, suggestion: suggestion)
    }

    private func stageDailyForm(
        _ dailyForm: DailyForm.Suggestion, exercise: PlannedExercise,
        suggestion: (LoggedSet) -> WeightSuggestion.Range?
    ) {
        for set in exercise.sortedLoggedSets where !Self.isCompleted(set) && !touched.contains(set.id) {
            guard let weight = dailyForm.weights[set.id] else { continue }
            setWeight(weight, set: set, exercise: exercise, suggestion: suggestion(set))
        }
        dailyFormResolved.insert(exercise.id)
    }

    public func stepReps(
        _ delta: Int, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.reps = max(0, values.reps + delta)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Issue #606: the reps wheel in the log sheet sets the value directly. Clamped ≥ 0.
    public func setReps(
        _ reps: Int, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.reps = max(0, reps)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Steps the pending hold duration by 5 seconds per unit `delta` (chevron/drag stepper for
    /// `.time`-measured exercises), clamped ≥ 0.
    public func stepDuration(
        _ delta: Int, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.durationSeconds = max(0, (values.durationSeconds ?? 0) + Double(delta) * 5)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Sets the pending hold duration to an exact value — the touch-and-hold keypad path
    /// (`mm:ss` or bare-seconds parsing lives in the UI layer; this stores the resolved seconds).
    /// Clamped ≥ 0.
    public func setDuration(
        _ seconds: Double, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.durationSeconds = max(0, seconds)
        pending[set.id] = values
        touched.insert(set.id)
    }

    public func stepRPE(
        _ delta: Int, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.rpe = min(max(values.rpe + Double(delta) * 0.5, RPETable.minRPE), RPETable.maxRPE)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Issue #508: the RPE quick pick (6–10) in the log sheet sets the value directly.
    public func setRPE(
        _ rpe: Double, set: LoggedSet, exercise: PlannedExercise,
        suggestion: WeightSuggestion.Range?
    ) {
        var values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        values.rpe = min(max((rpe * 2).rounded() / 2, RPETable.minRPE), RPETable.maxRPE)
        pending[set.id] = values
        touched.insert(set.id)
    }

    /// Issue #508: whether a tap on this open set may log it straight away with the values the
    /// row shows. Not when the tap can't know the real value: an AMRAP row (the reps are what
    /// the athlete managed), a held `.time` set (the hold has to run), or a weighted set without
    /// any weight to propose. Those open the log sheet instead.
    public func canQuickLog(
        _ set: LoggedSet, exercise: PlannedExercise, suggestion: WeightSuggestion.Range?
    ) -> Bool {
        guard !Self.isCompleted(set), exercise.status != .skipped else { return false }
        let effective = exercise.effectiveExercise
        let target = effective?.target ?? .reps
        if target == .time { return false }
        if exercise.plannedSets > 0 && exercise.plan(forSet: set.setIndex).isAMRAP(for: target) { return false }
        let values = pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        if effective?.isLoaded ?? true, (values.weight ?? 0) <= 0 { return false }
        return values.reps > 0
    }

    /// Issue #508: a tap on a logged set edits it in place. Stages its stored values as pending
    /// (like a reopen) but leaves the set logged, so cancelling the sheet changes nothing.
    public func beginEditing(_ set: LoggedSet, exercise: PlannedExercise) {
        pending[set.id] = PendingSet(
            weight: set.weight > 0 ? set.weight : nil,
            reps: set.reps,
            rpe: set.rpe ?? exercise.plan(forSet: set.setIndex).rpe,
            durationSeconds: set.durationSeconds
        )
        touched.insert(set.id)
    }

    public func clearPending(for setID: UUID) {
        pending[setID] = nil
        touched.remove(setID)
    }

    // MARK: - Per-set target (gym-added exercises)

    /// Target weight per set row of a gym-added exercise. Session-scoped like `pending` — each
    /// row owns its value; the exercise-level `plannedWeightManual` (the manual weight set in
    /// the day planner) only seeds unset rows. 0 = explicitly cleared (displays "—", no fallback).
    public var targetWeights: [UUID: Double] = [:]

    /// Resolved target for one set row; nil when none is set. The per-set plan weight (base:
    /// `plannedWeightManual`) seeds unset rows.
    public func targetWeight(for set: LoggedSet, exercise: PlannedExercise) -> Double? {
        let planned = exercise.planWeightsApply ? exercise.plan(forSet: set.setIndex).weight : nil
        let value = targetWeights[set.id] ?? planned ?? 0
        return value > 0 ? value : nil
    }

    /// Steps ONLY this row's target — never the exercise plan, never other rows' values. Snaps
    /// onto the `stepKg` grid like `steppedWeight` (issue #510).
    public func stepTargetWeight(
        _ delta: Int, set: LoggedSet, exercise: PlannedExercise, stepKg: Double
    ) {
        let current = targetWeight(for: set, exercise: exercise) ?? 0
        targetWeights[set.id] = Self.steppedWeight(from: current, delta: delta, stepKg: stepKg)
    }

    // MARK: - Delete undo

    /// Snapshot of a deleted set (values + this session's pending state) so the card's undo
    /// button can restore it. Kept with the day's session draft (`Draft.deleted`, live review
    /// K-5), so the stack outlives the screen and a relaunch until the day ends.
    nonisolated public struct DeletedSet: Equatable, Codable, Sendable {
        public var setIndex: Int
        public var reps: Int
        public var weight: Double
        public var rpe: Double?
        public var completedAt: Date?
        public var pending: PendingSet?
        public var wasTouched: Bool
        public var targetWeight: Double?
        public var durationSeconds: Double?

        public init(
            setIndex: Int, reps: Int, weight: Double, rpe: Double?, completedAt: Date?,
            pending: PendingSet?, wasTouched: Bool, targetWeight: Double?,
            durationSeconds: Double? = nil
        ) {
            self.setIndex = setIndex
            self.reps = reps
            self.weight = weight
            self.rpe = rpe
            self.completedAt = completedAt
            self.pending = pending
            self.wasTouched = wasTouched
            self.targetWeight = targetWeight
            self.durationSeconds = durationSeconds
        }
    }

    /// Per-exercise undo stacks (last deleted on top).
    public var deleted: [UUID: [DeletedSet]] = [:]

    public func recordDeleted(_ set: LoggedSet, exerciseID: UUID) {
        deleted[exerciseID, default: []].append(DeletedSet(
            setIndex: set.setIndex,
            reps: set.reps,
            weight: set.weight,
            rpe: set.rpe,
            completedAt: set.completedAt,
            pending: pending[set.id],
            wasTouched: touched.contains(set.id),
            targetWeight: targetWeights[set.id],
            durationSeconds: set.durationSeconds
        ))
    }

    public func hasDeleted(exerciseID: UUID) -> Bool {
        !(deleted[exerciseID]?.isEmpty ?? true)
    }

    /// Issue #422: a deleted set that was logged still waits on the undo stack — Replace/Remove
    /// would discard it for good, so they aren't offered meanwhile.
    public func hasDeletedLoggedSet(exerciseID: UUID) -> Bool {
        deleted[exerciseID]?.contains { $0.completedAt != nil || $0.weight > 0 } ?? false
    }

    public func popDeleted(exerciseID: UUID) -> DeletedSet? {
        guard var stack = deleted[exerciseID], !stack.isEmpty else { return nil }
        let snapshot = stack.removeLast()
        deleted[exerciseID] = stack.isEmpty ? nil : stack
        return snapshot
    }

    // MARK: - Previous-week memo

    /// Memoized `SessionSuggestions.previousWeekSet(for:exercise:)` results, keyed by
    /// `LoggedSet.id`. Cacheable because the previous cycle's logged data is immutable while this
    /// session's screen is open — but the lookup also depends on THIS session's state: the match
    /// key into last week is the set's own `setIndex` and the comparison counterpart follows
    /// `effectiveExercise`. Both can change mid-session, so `clearPreviousWeekSets()` must run
    /// on an exercise substitution AND on any reindexing mutation
    /// (`SessionLogStore.deleteSet`/`undoDeleteSet` renumber the surviving rows). New sets from
    /// `materializeSets`/`addSet`/undo get fresh ids, so lazy population on first access covers
    /// them without any explicit seeding.
    ///
    /// `@ObservationIgnored` is LOAD-BEARING: this cache is written during SwiftUI body evaluation
    /// (every `ExerciseCardView` row reads it while rendering), and `@Observable` would otherwise
    /// register that write as a mutation of an observed property — re-triggering the very body
    /// evaluation that's writing it, an infinite write-during-body loop.
    @ObservationIgnored
    private var previousWeekSets: [UUID: SessionSuggestions.PreviousWeekSet?] = [:]

    /// Returns last week's logged values for this set, computing and caching them on first
    /// access. The dictionary lookup yields a doubly-optional value (present-but-nil vs. absent);
    /// `if let memo = …` unwraps exactly one optional layer, so a cached `nil` result (no
    /// comparable set last week) is returned directly without recomputing.
    public func previousWeekSet(
        for set: LoggedSet, exercise: PlannedExercise
    ) -> SessionSuggestions.PreviousWeekSet? {
        if let memo = previousWeekSets[set.id] {
            return memo
        }
        let value = SessionSuggestions.previousWeekSet(for: set, exercise: exercise)
        previousWeekSets[set.id] = value
        return value
    }

    /// Invalidates the entire memo. Two events change what "last week" means for already-cached
    /// set ids: an exercise substitution swaps `effectiveExercise` (the comparison counterpart
    /// changes identity), and a delete/undo reindexes the surviving sets' `setIndex` (the match
    /// key into last week's rows shifts). Clearing the whole cache (rather than tracking which
    /// entries are affected) is fine — both events are rare next to stepper ticks.
    public func clearPreviousWeekSets() {
        previousWeekSets = [:]
    }
}

extension TrainingSessionModel {
    /// The performed exercise's last hold from an earlier day (issue #523).
    private func lastHold(for exercise: PlannedExercise) -> Double? {
        let performed = exercise.effectiveExercise
        if let memo = lastHolds[exercise.id], memo.exerciseID == performed?.id {
            return memo.seconds
        }
        let seconds = performed?.lastHoldSeconds(excludingDay: exercise.day)
        lastHolds[exercise.id] = (performed?.id, seconds)
        return seconds
    }
}

// MARK: - Draft (live review K-3, K-5)

extension TrainingSessionModel {
    /// What the screen keeps beyond the store between launches: everything staged but not yet
    /// logged. Without it a reopened set (whose stored values the reopen clears) lost its values
    /// with the screen, and a taken day-form suggestion was laid again over sets the athlete had
    /// adjusted by hand, because `touched` came back empty.
    nonisolated public struct Draft: Codable, Equatable, Sendable {
        public var pending: [UUID: PendingSet]
        public var touched: Set<UUID>
        public var targetWeights: [UUID: Double]
        public var deleted: [UUID: [DeletedSet]]

        public init(
            pending: [UUID: PendingSet] = [:], touched: Set<UUID> = [],
            targetWeights: [UUID: Double] = [:], deleted: [UUID: [DeletedSet]] = [:]
        ) {
            self.pending = pending
            self.touched = touched
            self.targetWeights = targetWeights
            self.deleted = deleted
        }

        public var isEmpty: Bool {
            pending.isEmpty && touched.isEmpty && targetWeights.isEmpty && deleted.isEmpty
        }
    }

    /// The session's staged state right now.
    public var draft: Draft {
        Draft(pending: pending, touched: touched, targetWeights: targetWeights, deleted: deleted)
    }

    /// Brings a stored draft back, over what this screen staged meanwhile (a restored day-form
    /// suggestion may already have run). Pending values and `touched` only for `openSetIDs`: a
    /// set logged since has nothing to stage, and an edit of a logged set that was cut off by a
    /// relaunch starts fresh. Target weights only for rows that still exist (`liveSetIDs`).
    public func merge(_ draft: Draft, openSetIDs: Set<UUID>, liveSetIDs: Set<UUID>) {
        for (id, values) in draft.pending where openSetIDs.contains(id) {
            pending[id] = values
        }
        touched.formUnion(draft.touched.intersection(openSetIDs))
        for (id, weight) in draft.targetWeights where liveSetIDs.contains(id) {
            targetWeights[id] = weight
        }
        for (exerciseID, stack) in draft.deleted where !stack.isEmpty {
            deleted[exerciseID] = stack + (deleted[exerciseID] ?? [])
        }
    }
}
