import Foundation
import SwiftData

/// Testable SwiftData-mutation core of the live training session — the logic that used to live
/// directly in `TrainingSessionScreen`. The screen now owns only presentation/scroll state and
/// forwards every session action here with an explicit `SessionContext` (its `@Query` results +
/// `modelContext` + weight-step setting). Extracted so it is unit-testable without a hosting view.
///
/// Split across files by concern: this file holds materialization, set completion/reactivation
/// (incl. the 1RM-PR detection) and day start/finish; `SessionLogStore+Sets.swift` holds
/// delete/undo/add/substitute plus exercise-level actions (skip/unskip, issue #415).
@Observable @MainActor public final class SessionLogStore {
    public var model = TrainingSessionModel()

    /// The clock behind every time the store stamps or resolves against "now": a set's
    /// `completedAt`, the tracked 1RM a new record is measured against, and the day an adopted
    /// record takes effect. The app keeps the default; tests and the time-lapse simulation
    /// (issue #660) set their own, so a past year can be trained through with its real dates.
    @ObservationIgnored public var now: () -> Date = { Date() }

    public init() {}

    /// Outcome of toggling a set's completion, so the caller (screen) can drive its own UI state
    /// (auto-advance scroll, the 1RM-celebration overlay, issue #43 auto-finish) without the
    /// store touching view state.
    public struct CompletionOutcome: Equatable {
        public var didReactivate: Bool
        public var newRecord: OneRepMaxPR?
        public var advanceToExerciseId: UUID?
        /// True when this completion left the day fully logged (`TrainingSessionModel
        /// .isFullyLogged`) while it was still `.planned` — the store only signals this; the
        /// caller (screen) performs the actual finish, since the stopwatch duration lives in
        /// view state the store doesn't have access to.
        public var shouldAutoFinishDay: Bool

        public init(
            didReactivate: Bool, newRecord: OneRepMaxPR?, advanceToExerciseId: UUID?,
            shouldAutoFinishDay: Bool
        ) {
            self.didReactivate = didReactivate
            self.newRecord = newRecord
            self.advanceToExerciseId = advanceToExerciseId
            self.shouldAutoFinishDay = shouldAutoFinishDay
        }
    }

    /// A "adopt this new 1RM?" offer queued after a strong set on a main lift.
    public struct OneRepMaxPR: Equatable, Identifiable {
        public let exerciseId: UUID
        public let exerciseName: String
        public let newValue: Double
        public let currentValue: Double
        /// The logged set's own weight/reps/RPE that produced `newValue` — issue #356's
        /// provenance line, so the celebration can show its estimate is derived FROM this exact
        /// set rather than presenting `newValue` as a directly observed max.
        public let sourceWeight: Double
        public let sourceReps: Int
        public let sourceRPE: Double
        /// The day the set was done, when it isn't today (a set from a scanned weekly sheet, review
        /// N3): the record is dated to it. nil = today.
        public let sourceDate: Date?
        public var id: UUID { exerciseId }

        public init(
            exerciseId: UUID, exerciseName: String, newValue: Double, currentValue: Double,
            sourceWeight: Double, sourceReps: Int, sourceRPE: Double, sourceDate: Date? = nil
        ) {
            self.sourceDate = sourceDate
            self.exerciseId = exerciseId
            self.exerciseName = exerciseName
            self.newValue = newValue
            self.currentValue = currentValue
            self.sourceWeight = sourceWeight
            self.sourceReps = sourceReps
            self.sourceRPE = sourceRPE
        }
    }

    // MARK: - Materialization

    /// Creates the planned set rows on first open. Never materializes into a finished workout
    /// (read-only view — callers should check `day.status` before calling, mirroring the
    /// original screen's `!isReadOnly` guard). Returns the id of the first not-yet-done exercise
    /// (for the caller to scroll to), or nil when every exercise is already done / there are none.
    @discardableResult
    public func materializeSets(for day: TrainingDay, in ctx: SessionContext) -> UUID? {
        let ordered = day.sortedExercises
        var inserted = false
        for exercise in ordered where exercise.loggedSets.isEmpty && exercise.plannedSets > 0 {
            insertPlannedRows(for: exercise, in: ctx)
            inserted = true
        }
        if inserted {
            ctx.context.saveChanges()
        }
        return ordered.first { !TrainingSessionModel.isExerciseResolved($0) }?.id
    }

    /// Whether fresh rows of `exercise` pre-fill `reps` from the plan: always, EXCEPT when the
    /// effective exercise is bodyweight-reps-targeted. There, reps is the field `isSkipped` gates
    /// on (mirroring how a loaded exercise never pre-fills `weight`, its own gating field), so
    /// pre-filling it would render every fresh row as already performed (issue #422).
    static func prefillsPlannedReps(_ exercise: PlannedExercise) -> Bool {
        guard let effective = exercise.effectiveExercise else { return true }
        return effective.isLoaded || effective.target != .reps
    }

    /// Inserts one open row per planned set (`resolvedSetPlans`), pre-filled for the CURRENT
    /// effective exercise. Shared by `materializeSets` and `applySubstitution` (issue #422) so the
    /// two can't drift apart. The caller saves.
    func insertPlannedRows(for exercise: PlannedExercise, in ctx: SessionContext) {
        let prefillsReps = Self.prefillsPlannedReps(exercise)
        for (index, plan) in exercise.resolvedSetPlans.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.exercise = exercise
            if prefillsReps {
                set.reps = plan.reps
            }
            ctx.context.insert(set)
        }
    }

    // MARK: - Set completion

    /// Complete an open set (commit pending values + stamp) or re-activate a completed one
    /// (values back to pending, row reopens) — swipe-right on the active row, touch-and-hold
    /// menu on the others.
    public func toggleCompleted(
        _ set: LoggedSet, exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext
    ) -> CompletionOutcome {
        if TrainingSessionModel.isCompleted(set) {
            reactivate(set, exercise: exercise, in: ctx)
            return CompletionOutcome(
                didReactivate: true, newRecord: nil, advanceToExerciseId: nil,
                shouldAutoFinishDay: false
            )
        }
        return complete(set, exercise: exercise, day: day, in: ctx)
    }

    private func complete(
        _ set: LoggedSet, exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext
    ) -> CompletionOutcome {
        let values = effectiveValues(for: set, exercise: exercise, day: day, in: ctx)
        // A plain bodyweight exercise has no weight cell, so a seeded plan weight (e.g. one kept
        // from a loaded exercise this slot was swapped from) must not be stored invisibly — it
        // would surface as added weight if the exercise later becomes `bodyweightPlus` (#430).
        let recordsWeight = exercise.effectiveExercise?.recordsWeight ?? true
        set.weight = recordsWeight ? (values.weight ?? 0) : 0
        set.reps = values.reps
        // 0 is "no RPE" (a lighter row, issue #1117): stored as none, not as a rating.
        set.rpe = values.rpe > 0 ? values.rpe : nil
        set.durationSeconds = values.durationSeconds
        set.completedAt = now()
        model.clearPending(for: set.id)
        // A set logged on a day marked missed means it is trained after all: the day is planned
        // again, so everything that looks after a session under way (the stopwatch's banking,
        // the staged draft, the auto-finish) treats it as one, and its sets count once finished.
        // A row confirmed empty is no training and leaves the day missed.
        if day.status == .skipped, !day.isCycling, !set.isSkipped { day.status = .planned }
        ctx.context.saveChanges()

        let newRecord = detectNewOneRM(for: exercise, values: values, on: day, in: ctx)
        let advanceId = advanceTarget(after: exercise, day: day)
        let shouldAutoFinishDay = day.status == .planned && TrainingSessionModel.isFullyLogged(day)
        return CompletionOutcome(
            didReactivate: false, newRecord: newRecord, advanceToExerciseId: advanceId,
            shouldAutoFinishDay: shouldAutoFinishDay
        )
    }

    /// After a completed set on a **main lift**, offer to adopt a higher 1RM implied by the logged
    /// weight/reps/RPE (e.g. a lower-than-planned RPE ⇒ a stronger set), but only from a set at
    /// RPE ≥ 7 with at most 8 reps (`OneRepMax.isReliableEstimate`, issue #503: adopting the
    /// shaky estimate of an easy or long set would shift every later suggestion). Prompts at most
    /// once per exercise per session. The record test itself is the shared `OneRepMax.newRecord` (issue
    /// #416: also used by `LiftProgression`'s ★ annotation, so both agree exactly). Adopting (via
    /// `adoptRecord`) records a new dated value; the running block keeps its frozen plan
    /// (`TrainingBlock.plannedOneRepMaxes`). Note `current` below deliberately does NOT match the
    /// weight suggestion shown on screen: it's the live tracked max
    /// (`OneRepMax.effective(for:allMetrics:snapshot:)`, no `block:`), while the on-screen
    /// suggestion resolves through `SessionSuggestions.range` → `OneRepMax.effective(for:
    /// allMetrics:block:snapshot:)`, the block-aware max that may be frozen. The grid the two round
    /// to is identical; the 1RM they round from need not be — a set that beats what the tracked max
    /// implies is a genuine record regardless of what the block itself was planned against. This
    /// divergence became reachable in practice only once #351 made block freezes actually populate.
    ///
    /// Issues #704, #708: the tracked max may sit below what the athlete can lift (an adopted
    /// lower estimate, a max never raised); an ordinary set above it is then no record. So the
    /// set must also clear the bar of the lift's history as of before `day`
    /// (`OneRepMaxEstimate.RecordHistory.bar`): above the estimate's upper edge and, after an
    /// adopted estimate, above the best of the last six weeks. A lasting higher level is the
    /// estimate proposal's business. The history is only read for a set that beat the tracked max.
    private func detectNewOneRM(
        for exercise: PlannedExercise, values: TrainingSessionModel.PendingSet, on day: TrainingDay,
        in ctx: SessionContext
    ) -> OneRepMaxPR? {
        let snapshot = PhysiologyResolver.snapshot(for: now(), in: ctx.snapshots)
        guard let metric = exercise.effectiveExercise, metric.kind == .mainLift,
              metric.isLoaded,
              !model.oneRMPrompted.contains(metric.id),
              let weight = values.weight,
              // Compare against the athlete's *current* tracked max (what a new record
              // supersedes), not the block's frozen plan. No tracked max yet ⇒ first value
              // stays in Settings.
              let current = OneRepMax.effective(for: metric, allMetrics: ctx.allMetrics, snapshot: snapshot)
        else { return nil }
        let step = metric.resolvedWeightStepKg(global: ctx.increment)
        guard let rounded = OneRepMax.newRecord(
            weight: weight, reps: values.reps, rpe: values.rpe, current: current,
            increment: step, oneRMIncrement: ctx.oneRMIncrement, curve: ctx.curves.curve(for: metric)
        ) else { return nil }
        let bar = OneRepMaxEstimate.recordHistory(for: metric, curves: ctx.curves).bar(
            tracked: current, source: snapshot?.oneRMSources[metric.id], before: day.date
        )
        guard OneRepMax.newRecord(
            weight: weight, reps: values.reps, rpe: values.rpe, bar: bar,
            increment: step, oneRMIncrement: ctx.oneRMIncrement
        ) != nil else { return nil }
        model.oneRMPrompted.insert(metric.id)
        return OneRepMaxPR(
            exerciseId: metric.id, exerciseName: metric.name,
            newValue: rounded, currentValue: current,
            sourceWeight: weight, sourceReps: values.reps, sourceRPE: values.rpe
        )
    }

    /// Records the adopted 1RM effective today (or from its set's day, `sourceDate`), superseding
    /// the current tracked value. Tagged `.projected` — an adopted RPE-table estimate, not a
    /// manually entered/actually lifted max (see `OneRMSource`) — though it still fully supersedes
    /// the prior value for weight suggestions; the separation is labeling and history, not
    /// ignoring the projection.
    public func adoptRecord(
        _ record: OneRepMaxPR, profile: AthleteProfile, in ctx: SessionContext, now date: Date? = nil
    ) {
        // The store's clock unless the caller names the moment.
        let now = date ?? self.now()
        let recorded = OneRepMax.record(
            record.newValue, for: record.exerciseId, profile: profile,
            snapshots: ctx.snapshots, context: ctx.context, at: record.sourceDate, now: now, source: .projected
        )
        // Review N3: dated to its set's day, the record must still hold today, as the preview
        // promised; a later 1RM of its own (not a copy of the superseded value) would keep winning.
        guard record.sourceDate != nil else { return }
        let snapshots = ctx.snapshots.contains { $0 === recorded } ? ctx.snapshots : ctx.snapshots + [recorded]
        let today = PhysiologyResolver.snapshot(for: now, in: snapshots)?.oneRepMaxes[record.exerciseId] ?? 0
        guard today < record.newValue else { return }
        OneRepMax.record(
            record.newValue, for: record.exerciseId, profile: profile,
            snapshots: snapshots, context: ctx.context, now: now, source: .projected
        )
    }

    /// Issue #508: saves the edited values of an already logged set, keeping it logged and its
    /// original `completedAt` (nil stays nil on an unstamped legacy row). Returns a new 1RM record if the edit makes one (the same detection
    /// as a fresh completion, once per exercise and session). No-op for an open set.
    @discardableResult
    public func amend(
        _ set: LoggedSet, exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext
    ) -> OneRepMaxPR? {
        // `isCompleted`, not `completedAt`: rows from before the stamp existed read as logged by
        // their values, and the card routes their tap here too.
        guard TrainingSessionModel.isCompleted(set) else { return nil }
        let values = effectiveValues(for: set, exercise: exercise, day: day, in: ctx)
        let recordsWeight = exercise.effectiveExercise?.recordsWeight ?? true
        set.weight = recordsWeight ? (values.weight ?? 0) : 0
        set.reps = values.reps
        // 0 is "no RPE" (a lighter row, issue #1117): stored as none, not as a rating.
        set.rpe = values.rpe > 0 ? values.rpe : nil
        set.durationSeconds = values.durationSeconds
        model.clearPending(for: set.id)
        ctx.context.saveChanges()
        return detectNewOneRM(for: exercise, values: values, on: day, in: ctx)
    }

    private func reactivate(_ set: LoggedSet, exercise: PlannedExercise, in ctx: SessionContext) {
        model.pending[set.id] = TrainingSessionModel.PendingSet(
            weight: set.weight > 0 ? set.weight : nil,
            reps: set.reps,
            rpe: set.rpe ?? exercise.plan(for: set).rpe,
            durationSeconds: set.durationSeconds
        )
        model.touched.insert(set.id)
        // The prompt marker is set at detection time, not at adoption — reopening the set must
        // re-arm detection or a declined record can never re-appear (issue #211). Without a
        // reopen, the same-exercise second-set suppression stays as designed.
        if let metricId = exercise.effectiveExercise?.id {
            model.oneRMPrompted.remove(metricId)
        }
        set.weight = 0
        set.reps = 0
        set.rpe = nil
        set.durationSeconds = nil
        set.completedAt = nil
        ctx.context.saveChanges()
    }

    /// All sets of the card resolved (done OR skipped, issue #415 — see
    /// `TrainingSessionModel.isExerciseResolved`) → the id of the next not-resolved exercise to
    /// auto-advance to, or nil when this exercise isn't resolved yet or there is no following open
    /// exercise. Internal (not `private`) so `SessionLogStore+Sets.skipExercise` can call it too.
    func advanceTarget(after exercise: PlannedExercise, day: TrainingDay) -> UUID? {
        guard TrainingSessionModel.isExerciseResolved(exercise) else { return nil }
        let ordered = day.sortedExercises
        guard let index = ordered.firstIndex(where: { $0.id == exercise.id }) else { return nil }
        return ordered[(index + 1)...].first { !TrainingSessionModel.isExerciseResolved($0) }?.id
    }

    // MARK: - Stopwatch banking (issue #509)

    /// A strength day loses the shared stopwatch slot because another day logged its first set
    /// (issue #409): its elapsed time — idle-capped like a finish (#352) — goes onto the still
    /// planned day as `durationSeconds`, from where its next first set resumes it
    /// (`claimBankedDuration`), or a Finish without a running stopwatch takes it as the duration.
    /// Never touches a finished day. Returns the banked seconds.
    @discardableResult
    public func bankDisplacedStopwatch(
        _ state: ActiveWorkoutState, onto day: TrainingDay, now: Date, in ctx: SessionContext
    ) -> TimeInterval? {
        Self.bankDisplacedStopwatch(state, onto: day, now: now, context: ctx.context)
    }

    /// The same banking for a caller without a session, e.g. a ride that takes the stopwatch
    /// from a strength day (`RideDayActions.displace`).
    @discardableResult
    public static func bankDisplacedStopwatch(
        _ state: ActiveWorkoutState, onto day: TrainingDay, now: Date, context: ModelContext
    ) -> TimeInterval? {
        guard state.dayId == day.id, day.status == .planned, !day.isCycling else { return nil }
        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: day.latestCompletedAt, now: now
        ) ?? state
        let elapsed = normalized.elapsed(at: now)
        day.durationSeconds = elapsed
        context.saveChanges()
        return elapsed
    }

    /// The time a still-planned day banked earlier, handed to its stopwatch as it arms again —
    /// cleared on the day in the same step, so a later finish takes the stopwatch's total and
    /// never counts the banked time twice.
    @discardableResult
    public func claimBankedDuration(of day: TrainingDay, in ctx: SessionContext) -> TimeInterval? {
        guard day.status == .planned, let banked = day.durationSeconds else { return nil }
        day.durationSeconds = nil
        ctx.context.saveChanges()
        return banked
    }

    // MARK: - Day lifecycle

    /// The duration to stamp on finish: an already-recorded duration always wins, otherwise the
    /// stopwatch's elapsed time (`ActiveWorkoutState.elapsed(at:)`, pause-aware) when it was ever
    /// started, else nil (never started).
    public static func resolvedDuration(elapsed: TimeInterval?, existing: TimeInterval?) -> TimeInterval? {
        existing ?? elapsed
    }

    /// Issue #269: the pause-aware finish-time analytics stamped onto `TrainingDay` alongside
    /// `durationSeconds` — time to first working set (#268) and the "time between sets" summary
    /// (`RestTimeAnalytics`). Every member is nil-able and stamped with the same only-if-nil
    /// semantics as `durationSeconds`, so a second `finish` call never overwrites an already-
    /// recorded value. `init()` (all nil) is the no-metrics default for call sites that don't
    /// have any (e.g. tests exercising only the duration path).
    public nonisolated struct SessionFinishMetrics: Equatable, Sendable {
        public let timeToFirstSet: TimeInterval?
        public let averageSetGap: Double?
        public let setGapSampleCount: Int?

        public init(
            timeToFirstSet: TimeInterval? = nil, averageSetGap: Double? = nil,
            setGapSampleCount: Int? = nil
        ) {
            self.timeToFirstSet = timeToFirstSet
            self.averageSetGap = averageSetGap
            self.setGapSampleCount = setGapSampleCount
        }
    }

    /// Marks the day finished: stamps a duration when one wasn't already set (the running
    /// stopwatch's elapsed time), stamps `metrics` the same only-if-nil way (issue #269), sets
    /// the day to `.completed`, and saves.
    public func finish(
        _ day: TrainingDay, duration: TimeInterval?, metrics: SessionFinishMetrics = SessionFinishMetrics(),
        in ctx: SessionContext
    ) {
        if let duration, day.durationSeconds == nil {
            day.durationSeconds = duration
        }
        if let timeToFirstSet = metrics.timeToFirstSet, day.timeToFirstSetSeconds == nil {
            day.timeToFirstSetSeconds = timeToFirstSet
        }
        if let averageSetGap = metrics.averageSetGap, day.averageSetGapSeconds == nil {
            day.averageSetGapSeconds = averageSetGap
        }
        if let setGapSampleCount = metrics.setGapSampleCount, day.setGapSampleCount == nil {
            day.setGapSampleCount = setGapSampleCount
        }
        day.status = .completed
        ctx.context.saveChanges()
    }

    /// Escape hatch for an accidental finish: back to editable.
    ///
    /// Returns the day's duration before it is (conditionally) cleared, so the caller can
    /// re-anchor a resumed stopwatch into the past — nil when the day had no duration to resume
    /// from. `canClaimSlot` says whether the caller will actually win the global stopwatch slot
    /// (`WorkoutStopwatchSlot.canClaim`, evaluated by the caller since only it can read the
    /// `@AppStorage` state): when it's `true`, `durationSeconds` is cleared here because the
    /// caller is about to fold it into a fresh `ActiveWorkoutState` and a later Finish will
    /// re-derive it from the running stopwatch. When it's `false` — another day owns the slot —
    /// there will be no stopwatch to re-derive it from, so `durationSeconds` is left in place;
    /// clearing it there would discard a recorded duration with no way to recover it (issue
    /// #305). Never clear before the claim is known to succeed.
    ///
    /// Issue #269's `timeToFirstSetSeconds` / `averageSetGapSeconds` / `setGapSampleCount` are
    /// NEVER cleared here (issue #305 correction — they used to be, on the promise "a re-finish
    /// stamps fresh values"). That promise can't be kept: their only inputs
    /// (`ActiveWorkoutState.firstSetElapsed`, its `pauses` spans) die with the stopwatch slot at
    /// finish, so once cleared they can never be faithfully re-derived — a re-finish would
    /// permanently stamp nil / an inflated average instead. Leaving the original values in place
    /// means `finish`'s only-if-nil stamping keeps them exactly as first recorded across any
    /// number of reopen → re-finish cycles.
    ///
    /// Issue #392's `startedAt` is cleared UNCONDITIONALLY here, unlike `durationSeconds` above —
    /// a deliberate divergence, not an oversight. `durationSeconds` stays when `canClaimSlot` is
    /// false because discarding an already-recorded duration is irrecoverable (issue #305). A
    /// stale `startedAt` is a different, worse failure: with `canClaimSlot` false today, the
    /// slot may still be free (or the athlete may confirm a take-over) by the time Start is
    /// pressed on this day again — `stampStartedAt`'s `startedAt == nil` guard would then refuse
    /// to re-stamp, silently pairing THIS run's `latestCompletedAt` with the PREVIOUS run's
    /// start, and the exported event would silently span both. A start with no matching run is
    /// worse than no start at all (the pure `CalendarEventWindow` fallback handles "no start"
    /// gracefully; it can't detect "wrong start"). Nothing is lost by always clearing it: the
    /// reopened day is `.planned`, and Start is mandatory before logging (issue #268), so nothing
    /// reads a stale `startedAt` before a fresh Start re-stamps its own — even the `canClaimSlot
    /// == false` case above, where `durationSeconds` alone survives to be re-derived once a later
    /// Start finally succeeds.
    @discardableResult
    public func reopen(_ day: TrainingDay, in ctx: SessionContext, canClaimSlot: Bool = true) -> TimeInterval? {
        let duration = day.durationSeconds
        if canClaimSlot, duration != nil {
            day.durationSeconds = nil
        }
        // Review 20: reps logged before check-offs were stored count only on a finished day, so
        // the sets that count get a check-off before the day is open again.
        if LoggedSet.isLoggedBeforeCheckOffs(day) {
            let stamp = day.startedAt ?? day.date
            let counted = day.exercises.flatMap(\.loggedSets).filter { !$0.isSkipped }
            for set in counted { set.completedAt = stamp }
        }
        day.startedAt = nil
        day.status = .planned
        ctx.context.saveChanges()
        return duration
    }

    /// Issue #392: the day's calendar-export start time — stamped once, ONLY-IF-NIL, the moment
    /// the stopwatch is actually armed for this day. Both Start write paths in
    /// `TrainingSessionScreen` funnel through this so neither can forget to stamp it; never
    /// derived at finish, since a session can reach `.completed` via auto-finish (#43) with no
    /// Finish tap at all. Mirrors `reopen`/`skip`'s unconditional clear: those two are the only
    /// writers of `startedAt` besides this one.
    public func stampStartedAt(_ day: TrainingDay, at date: Date, in ctx: SessionContext) {
        guard day.startedAt == nil else { return }
        day.startedAt = date
        ctx.context.saveChanges()
    }

    /// Marks the day as missed — no logging took place. Mirrors `finish`/`reopen`: clears any
    /// recorded duration (a skipped session has none) and sets `.skipped`. Logged rows are left
    /// intact (non-destructive & reversible — re-opening the day and finishing it restores
    /// `.completed`); `.skipped` days are excluded from every aggregate regardless of their rows.
    /// Issue #269: also clears the finish-time analytics fields, mirroring `durationSeconds`.
    /// Issue #392: `startedAt` clears the same unconditional way — a skipped session has no
    /// start to report, and a later re-run of this day re-stamps its own.
    public func skip(_ day: TrainingDay, in ctx: SessionContext) {
        day.durationSeconds = nil
        day.timeToFirstSetSeconds = nil
        day.averageSetGapSeconds = nil
        day.setGapSampleCount = nil
        day.startedAt = nil
        day.status = .skipped
        ctx.context.saveChanges()
    }

    // MARK: - Start (issue #600)

    /// Whether the live session offers an explicit Start: a planned strength day whose
    /// stopwatch isn't armed (`isArmed`, read by the caller from the slot), that was never
    /// started and has no logged set yet (pre-filled rows don't count, as in `canResetStart`).
    /// Start arms the stopwatch the moment the athlete walks in, so the warm-up counts; without
    /// it the first logged set still arms it (issue #509).
    public static func offersStart(_ day: TrainingDay, isArmed: Bool) -> Bool {
        guard !day.isCycling, day.status == .planned, !isArmed, day.startedAt == nil else { return false }
        return !day.exercises.contains { exercise in
            exercise.loggedSets.contains(where: \.holdsRecordedValue)
        }
    }

    // MARK: - Reset (issue #569)

    /// Whether a still planned strength day carries anything of a start: the stopwatch
    /// (`ownsStopwatch`, read by the caller from the slot), a start time, banked time, logged
    /// sets, a skipped exercise or an answered day-form hint. A day without any of it is
    /// already as planned, so there is nothing to reset.
    public static func canResetStart(_ day: TrainingDay, ownsStopwatch: Bool) -> Bool {
        guard !day.isCycling, day.status == .planned else { return false }
        if ownsStopwatch || day.startedAt != nil || day.durationSeconds != nil { return true }
        return day.exercises.contains { exercise in
            exercise.status == .skipped || exercise.dailyFormDecision != nil
                || exercise.loggedSets.contains(where: \.holdsRecordedValue)
        }
    }

    /// A session started by mistake goes back to planned, as if it had never been opened: every
    /// set row goes and is laid out fresh from the plan, skipped exercises and day-form answers
    /// go, and so do the start time, banked time and finish analytics. The plan itself — an
    /// exercise swapped or added at the gym — stays. The caller clears the stopwatch slot when
    /// this day owns it (`WorkoutStopwatchSlot.canClear`) and leaves the screen, whose
    /// in-memory pending values belonged to the old rows. A 1RM adopted on the way stays.
    public func resetStart(_ day: TrainingDay, in ctx: SessionContext) {
        guard !day.isCycling, day.status == .planned else { return }
        let exercises = day.sortedExercises
        for exercise in exercises {
            for set in exercise.loggedSets {
                model.clearPending(for: set.id)
                ctx.context.delete(set)
            }
            exercise.status = .planned
            exercise.dailyFormDecision = nil
        }
        day.startedAt = nil
        day.durationSeconds = nil
        day.timeToFirstSetSeconds = nil
        day.averageSetGapSeconds = nil
        day.setGapSampleCount = nil
        // The deletes reach the inverse arrays only with a save; lay the fresh rows out after it.
        ctx.context.saveChanges()
        for exercise in exercises {
            if exercise.plannedSets > 0 {
                insertPlannedRows(for: exercise, in: ctx)
            } else {
                // An exercise added at the gym has no plan of its own: one open row, like `addExtra`.
                let set = LoggedSet()
                set.setIndex = 0
                set.exercise = exercise
                ctx.context.insert(set)
            }
        }
        model.clearPreviousWeekSets()
        ctx.context.saveChanges()
    }

    // MARK: - Shared suggestion lookup

    /// Thin wrapper around `SessionSuggestions.range`, resolving the day's owning block through
    /// the exercise's day (mirrors `TrainingSessionScreen.suggestion(for:set:on:)`); a set's row
    /// is read after the sets before it that day.
    func suggestion(
        for exercise: PlannedExercise, set: LoggedSet?, on date: Date, in ctx: SessionContext
    ) -> WeightSuggestion.Range? {
        let plan = set.map { exercise.plan(for: $0) } ?? exercise.baseSetPlan
        // Issue #1091: a later row at the same RPE is planned lighter by the sets before it.
        let priorSets = set.map { SetPosition.priorSets(beforeRow: $0.setIndex, of: exercise) } ?? 0
        return SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: ctx.allMetrics, snapshots: ctx.snapshots,
            block: exercise.day?.cycle?.block, date: date, increment: ctx.increment, curves: ctx.curves,
            priorSets: priorSets
        )
    }

    /// `model.pendingValues(for:exercise:suggestion:)`, with the suggestion resolved for THIS
    /// set/day — the composition shared by `complete` and `SessionLogStore+Sets.inheritedValues`
    /// (which layers its own "carry the previous row's persisted values forward" override on top).
    func effectiveValues(
        for set: LoggedSet, exercise: PlannedExercise, day: TrainingDay, in ctx: SessionContext
    ) -> TrainingSessionModel.PendingSet {
        model.pendingValues(
            for: set, exercise: exercise,
            suggestion: suggestion(for: exercise, set: set, on: day.date, in: ctx)
        )
    }

    // MARK: - Shared set-row reindexing

    /// Renumbers `rows` (already in the desired final order) to sequential `setIndex` values
    /// 0..<n. Shared by `deleteSet` and `undoDeleteSet` (`SessionLogStore+Sets.swift`) so the
    /// "assign sequential indices to an ordered row list" step exists in exactly one place.
    static func reindex(_ rows: [LoggedSet]) {
        for (index, row) in rows.enumerated() {
            row.setIndex = index
        }
    }
}
