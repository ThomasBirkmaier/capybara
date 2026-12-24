import Foundation
import SwiftData

/// A strength day's session as its screen runs it (issue #676): the day, the screen's log store
/// and what the screen hands every store call. The screen builds one per action and keeps only
/// what is its own (dialogs, the hold, the rest timer, scrolling); the session walk plays the
/// same functions.
public struct StrengthSessionFlow {
    public let coordinator: SessionCoordinator
    public let day: TrainingDay
    public let store: SessionLogStore
    public let ctx: SessionContext
    /// The screen's: a finished day, and every session History opens.
    public let isReadOnly: Bool

    /// What arming the stopwatch would do, and the day that would lose it.
    public typealias Arm = (decision: WorkoutStopwatchSlot.FirstSetArm, displaced: TrainingDay?)

    /// The day's own stopwatch, running or paused; nil while it never started here.
    public var stopwatch: ActiveWorkoutState? { coordinator.stopwatch(of: day.id) }

    private var slots: any SessionSlots { coordinator.slots }
}

public extension SessionCoordinator {
    /// The strength session of `day` on a screen with `store`.
    func strength(
        _ day: TrainingDay, store: SessionLogStore, in ctx: SessionContext, isReadOnly: Bool
    ) -> StrengthSessionFlow {
        StrengthSessionFlow(coordinator: self, day: day, store: store, ctx: ctx, isReadOnly: isReadOnly)
    }

    /// The second half of a reset, once the screen that asked for it is gone: a fresh store lays
    /// the set rows of `dayID` out again, and what a screen staged meanwhile for the rows that
    /// just went is dropped.
    func layOutAfterReset(dayID: UUID, in ctx: SessionContext) {
        guard let planned = try? Self.day(id: dayID, in: ctx.context) else { return }
        SessionLogStore().resetStart(planned, in: ctx)
        drafts.remove(dayID: dayID)
    }
}

extension SessionCoordinator {
    /// The day with `id`, nil when it is gone. Throws when the store can't be read, which says
    /// nothing about the day.
    static func day(id: UUID, in context: ModelContext) throws -> TrainingDay? {
        var descriptor = FetchDescriptor<TrainingDay>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

// MARK: - Start & stopwatch arming (issues #509, #600)

public extension StrengthSessionFlow {

    /// Issue #600: the live view offers Start until the stopwatch runs or a set is logged,
    /// except while a ride holds the slot, where Start could not arm anything.
    func offersStart(now: Date) -> Bool {
        guard !isReadOnly, SessionLogStore.offersStart(day, isArmed: stopwatch != nil) else { return false }
        if case .leaveForRide = armDecision(now: now)?.decision { return false }
        return true
    }

    /// Start (issue #600) or, without it, the first logged set (issue #509) starts the day's
    /// stopwatch, through `WorkoutStopwatchSlot.armOnFirstSet`, so the slot's ownership rules
    /// hold: a free slot starts (resuming time this day banked earlier), another strength day's
    /// stopwatch is banked onto that day before this one takes the slot (#409, nothing is lost),
    /// and a ride in progress keeps the slot (a later set arms once the ride has ended).
    /// Nil on a read-only screen, while the day's stopwatch is armed, and when the slot's
    /// holder can't be looked up.
    func armDecision(now: Date) -> Arm? {
        guard !isReadOnly, stopwatch == nil else { return nil }
        let stored = slots.workout
        var displacedDay: TrainingDay?
        if let stored {
            // A store that can't be read doesn't say the holder's day is gone: arm nothing
            // rather than replace its stopwatch without banking its time.
            do {
                displacedDay = try SessionCoordinator.day(id: stored.dayId, in: ctx.context)
            } catch {
                return nil
            }
        }
        let decision = WorkoutStopwatchSlot.armOnFirstSet(
            storedState: stored, forDayID: day.id,
            bankedSeconds: day.status == .planned ? day.durationSeconds : nil,
            lastActivity: day.latestCompletedAt,
            slotHolder: .init(dayExists: displacedDay != nil, isRide: displacedDay?.isCycling ?? false),
            now: now
        )
        return (decision, displacedDay)
    }

    /// Whether arming here (Start or a set) would take the stopwatch from another running
    /// strength day. The screen asks first (issues #509, #600), so a stray tap while browsing
    /// another day never stops the session that is actually running.
    func armTakesOver(now: Date) -> Bool {
        if case .takeOver = armDecision(now: now)?.decision { return true }
        return false
    }

    /// Arms the day's stopwatch; a take-over counts as confirmed. Issue #392: the start time is
    /// stamped the moment the stopwatch is armed for this day, only if the day has none.
    func arm(now: Date) {
        guard let arm = armDecision(now: now) else { return }
        switch arm.decision {
        case .alreadyArmed, .leaveForRide:
            return
        case .start(let state):
            store.claimBankedDuration(of: day, in: ctx)
            slots.workoutRaw = state.encoded()
        case .takeOver(let state, let displaced):
            if let displacedDay = arm.displaced {
                store.bankDisplacedStopwatch(displaced, onto: displacedDay, now: now, in: ctx)
            }
            store.claimBankedDuration(of: day, in: ctx)
            slots.workoutRaw = state.encoded()
        }
        store.stampStartedAt(day, at: now, in: ctx)
    }
}

// MARK: - Sets

public extension StrengthSessionFlow {

    /// Logs an open set or reopens a logged one. Issue #509: logging (not reopening) a set arms
    /// the stopwatch if it isn't yet. Issue #268: the hidden "time to first working set" marker
    /// is written once, and only on a stopwatch that ran before this set (Start, issue #600, or
    /// a reopened day); a first set that arms the clock itself would record ~0.
    ///
    /// The caller finishes the day when the outcome asks for it (`finish`), after what it does
    /// itself with the outcome.
    func toggleCompleted(_ set: LoggedSet, exercise: PlannedExercise, now: Date) -> SessionLogStore.CompletionOutcome {
        let completing = !TrainingSessionModel.isCompleted(set)
        let wasArmed = stopwatch != nil
        if completing { arm(now: now) }
        let outcome = store.toggleCompleted(set, exercise: exercise, day: day, in: ctx)
        if wasArmed, !outcome.didReactivate, !set.isSkipped, let state = stopwatch, state.firstSetElapsed == nil {
            slots.workoutRaw = state.markingFirstSet(at: now).encoded()
        }
        return outcome
    }
}

// MARK: - The idle cap

public extension StrengthSessionFlow {

    /// The header's tick, once a second. Issue #352: a session left open and idle is capped, and
    /// a capped one that sees a set logged runs on. Both directions of `IdleSessionNormalizer`
    /// are idempotent, so the slot is written once per episode. A read-only screen never writes.
    func tick(now: Date) {
        guard !isReadOnly, let state = stopwatch else { return }
        let lastActivity = day.latestCompletedAt
        let normalized = state.isRunning
            ? IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)
            : IdleSessionNormalizer.resumeIfActivityResumed(state: state, lastActivity: lastActivity)
        guard let normalized, normalized != state else { return }
        slots.workoutRaw = normalized.encoded()
    }
}

// MARK: - Day lifecycle

public extension StrengthSessionFlow {

    /// Finish, and the auto-finish once every set is logged (issue #43): stamps the stopwatch's
    /// duration and frees the slot and the staged draft where they are this day's.
    ///
    /// Issue #352: the idle cap is normalized once, up front, and the same state feeds the
    /// duration and the finish metrics. A session left open and idle must not enshrine a
    /// wall-clock duration, and the pause the cap opens also keeps the idle gap out of
    /// `RestTimeAnalytics`.
    func finish(now: Date) {
        let normalized = IdleSessionNormalizer.normalize(
            state: stopwatch, lastActivity: day.latestCompletedAt, now: now
        )
        store.finish(
            day,
            duration: SessionLogStore.resolvedDuration(
                elapsed: normalized?.elapsed(at: now), existing: day.durationSeconds
            ),
            metrics: finishMetrics(state: normalized, now: now),
            in: ctx
        )
        coordinator.clearSlots(of: day.id)
        coordinator.drafts.remove(dayID: day.id)
    }

    /// Issue #269: the "time between sets" analytics stamped beside the duration: every performed
    /// set's `completedAt` across the day's exercises, through `RestTimeAnalytics` with the
    /// session's pauses left out, and #268's time to the first set. `state` is already
    /// idle-normalized.
    private func finishMetrics(state: ActiveWorkoutState?, now: Date) -> SessionLogStore.SessionFinishMetrics {
        let stamps = day.sortedExercises.flatMap { $0.performedSets.compactMap(\.completedAt) }
        let summary = RestTimeAnalytics.summary(
            completions: stamps, pauses: state?.closedPauseIntervals(at: now) ?? []
        )
        return SessionLogStore.SessionFinishMetrics(
            timeToFirstSet: state?.firstSetElapsed,
            averageSetGap: summary?.averageSeconds, setGapSampleCount: summary?.sampleCount
        )
    }

    /// Marks the day missed. It lets go of the stopwatch and the staged draft where they are its
    /// own, never another day's.
    func skip() {
        store.skip(day, in: ctx)
        coordinator.clearSlots(of: day.id)
        coordinator.drafts.remove(dayID: day.id)
    }

    /// Back to editable after an accidental finish. The stopwatch runs on where it stopped, but
    /// only when the slot is free or already this day's; the claim is decided before the store
    /// is called (issue #305), so a failed claim leaves the recorded duration on the day.
    /// The store clears the start time; a stopwatch that runs on here is the same session, so it
    /// keeps its start. `arm` would never stamp it again, as the slot is already this day's, and
    /// the finish after the reopen had no start (review 28). Without the slot the day stays
    /// without one until its stopwatch is armed.
    func reopen(now: Date) {
        let canClaim = WorkoutStopwatchSlot.canClaim(storedDayID: slots.workout?.dayId, forDayID: day.id)
        let start = day.startedAt
        let old = store.reopen(day, in: ctx, canClaimSlot: canClaim)
        if let old, canClaim {
            slots.workoutRaw = ActiveWorkoutState(dayId: day.id, accumulated: old, runningSince: now).encoded()
            store.stampStartedAt(day, at: start ?? now.addingTimeInterval(-old), in: ctx)
        }
    }

    // MARK: Reset (issue #569)

    /// A live, still planned day that carries anything of a start.
    var canResetStart: Bool {
        guard !isReadOnly else { return false }
        return SessionLogStore.canResetStart(
            day, ownsStopwatch: WorkoutStopwatchSlot.owns(storedDayID: slots.workout?.dayId, forDayID: day.id)
        )
    }

    /// The first half of a reset: frees this day's stopwatch and staged draft. The screen then
    /// leaves, and `SessionCoordinator.layOutAfterReset` lays the rows out afresh.
    func releaseForReset() {
        coordinator.clearSlots(of: day.id)
        coordinator.drafts.remove(dayID: day.id)
    }
}

// MARK: - The staged draft (live review K-3, K-5)

public extension StrengthSessionFlow {

    /// Brings back what an earlier screen of this day staged (values of open and reopened sets,
    /// which sets were adjusted by hand, gym target weights, the delete-undo stack). A skipped
    /// day's screen is as live as a planned one's, so it keeps its draft too; skipping,
    /// finishing, resetting and deleting the day drop it.
    func restoreDraft() {
        guard !isReadOnly, let stored = coordinator.drafts.load(dayID: day.id) else { return }
        let sets = day.sortedExercises.flatMap(\.sortedLoggedSets)
        store.model.merge(
            stored,
            openSetIDs: Set(sets.filter { !TrainingSessionModel.isCompleted($0) }.map(\.id)),
            liveSetIDs: Set(sets.map(\.id))
        )
    }

    /// Everything staged and not logged yet outlives the screen. The screen calls this only once
    /// it has restored the stored draft; an earlier save would overwrite it unread.
    func saveDraft(_ draft: TrainingSessionModel.Draft, now: Date) {
        guard !isReadOnly else { return }
        coordinator.drafts.save(draft, dayID: day.id, now: now)
    }
}
