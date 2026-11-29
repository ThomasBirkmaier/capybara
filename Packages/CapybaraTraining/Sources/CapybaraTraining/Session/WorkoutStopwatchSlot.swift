import Foundation

/// Ownership rules for the single global workout-stopwatch slot (`ActiveWorkoutState` in the
/// app's `@AppStorage`). One shared stopwatch spans every training day, so before a screen clears
/// or overwrites the slot it must check whether the stored stopwatch is ITS day's — otherwise
/// finishing/skipping/reopening one day erases another day's running stopwatch (e.g. two sessions
/// on the same calendar day). Pure (`nonisolated enum`) over the stored day id + the screen's day
/// id so the decision is unit-testable without a hosting view; the view maps its decoded
/// `@AppStorage` state down to these lightweight inputs.
nonisolated public enum WorkoutStopwatchSlot {

    /// The bare ownership predicate every mutation (pause, resume, clear, claim) starts from:
    /// does the stored slot belong to `dayID`? `canClear`/`canClaim`/`startClaim` below each
    /// answer a specific "so what next" question over this same check; the sensor hub's writes
    /// (`RideRecordingFlow.store`) use it directly, since pausing and resuming are neither a
    /// clear nor a claim.
    public static func owns(storedDayID: UUID?, forDayID dayID: UUID) -> Bool {
        storedDayID == dayID
    }

    /// May the slot be CLEARED (on finish/skip)? Only when the stored stopwatch belongs to this
    /// day. A free (`nil`) or foreign slot is left untouched so another day's stopwatch survives.
    public static func canClear(storedDayID: UUID?, forDayID dayID: UUID) -> Bool {
        owns(storedDayID: storedDayID, forDayID: dayID)
    }

    /// May the slot be CLAIMED (on reopen re-anchoring this day's stopwatch)? Only when it is free
    /// (no stored state) or already this day's. A slot owned by ANOTHER day is never stolen.
    public static func canClaim(storedDayID: UUID?, forDayID dayID: UUID) -> Bool {
        storedDayID == nil || storedDayID == dayID
    }

    /// Outcome of pressing Start (issue #305): the only slot write that used to have NO ownership
    /// guard, so Start against a foreign-owned slot silently erased another day's running
    /// stopwatch (elapsed time, pause spans, `firstSetElapsed`) with no way back. Refusing outright
    /// isn't viable either — logging a legitimately startable day (a same-calendar-day sibling, or
    /// a second Active block, #48) would then be permanently blocked by whichever day started
    /// first — so a foreign-owned slot routes to an explicit take-over decision instead of either
    /// extreme.
    public enum StartClaim: Equatable, Sendable {
        /// Slot is free — start the stopwatch with no further checks.
        case startFreely
        /// Slot is already this day's — resume in place, nothing foreign to take over.
        case resumeOwnDay
        /// Slot belongs to ANOTHER day — starting would destroy its elapsed time. The caller must
        /// get an explicit take-over confirmation before overwriting the slot.
        case foreignOwned
    }

    /// Pure decision for what pressing Start should do against the current slot — no SwiftUI, no
    /// `@AppStorage`, no dialog text; the caller maps `.foreignOwned` to its own confirmation UI.
    public static func startClaim(storedDayID: UUID?, forDayID dayID: UUID) -> StartClaim {
        guard let storedDayID else { return .startFreely }
        return storedDayID == dayID ? .resumeOwnDay : .foreignOwned
    }

    /// The `ActiveWorkoutState` pressing Start should WRITE for `dayID`, given the currently
    /// decoded stored state (if any) and the moment Start was pressed — wraps `startClaim`'s
    /// ownership decision with the actual state transition (issue #344).
    ///
    /// `.startFreely` writes a brand-new running state (`accumulated == 0`). `.resumeOwnDay`
    /// re-anchors the EXISTING stored state via `resumed(at:)` instead — `.resumeOwnDay` means
    /// "the slot is already this day's; resume in place, nothing foreign to take over", so
    /// overwriting it with a fresh `accumulated == 0` state (what a naive `.running(dayId:startedAt:)`
    /// would do) would silently discard whatever elapsed time this day's stopwatch had already
    /// banked — the opposite of what the case name promises. `.foreignOwned` returns `nil`: the
    /// caller must not write anything until an explicit take-over confirmation decides, so this
    /// never overwrites another day's running stopwatch on its own.
    ///
    /// `storedState` is expected non-nil whenever `startClaim` resolves to `.resumeOwnDay` (that
    /// outcome only happens when a stored day id matches `dayID`, which implies a decodable stored
    /// state) — the fallback to a fresh start below is defensive only, never expected to run.
    public static func startWrite(
        storedState: ActiveWorkoutState?, forDayID dayID: UUID, now: Date
    ) -> ActiveWorkoutState? {
        switch startClaim(storedDayID: storedState?.dayId, forDayID: dayID) {
        case .startFreely:
            return .running(dayId: dayID, startedAt: now)
        case .resumeOwnDay:
            guard let storedState else { return .running(dayId: dayID, startedAt: now) }
            return storedState.resumed(at: now)
        case .foreignOwned:
            return nil
        }
    }

    // MARK: - Armed by the first logged set (issue #509)

    /// What logging a set should do to the slot now that there is no Start button: the first
    /// logged set of a day starts its stopwatch.
    public enum FirstSetArm: Equatable, Sendable {
        /// The slot is already this day's (running or paused): nothing to write.
        case alreadyArmed
        /// Write this state for the day; the slot was free (or held an unreadable/stale day).
        case start(ActiveWorkoutState)
        /// Another strength day owns the slot. Bank `displaced`'s time onto that day first
        /// (`SessionLogStore.bankDisplacedStopwatch`), then write `state`: no time is ever lost
        /// (issue #409).
        case takeOver(ActiveWorkoutState, displaced: ActiveWorkoutState)
        /// A ride holds the slot (its live recording runs on it): leave it alone. The set is
        /// logged anyway, and a later set arms the stopwatch once the ride has ended.
        case leaveForRide
    }

    /// The day the stored stopwatch state belongs to, as `armOnFirstSet` needs to know it.
    public enum SlotHolder: Equatable, Sendable {
        /// The stored day no longer exists.
        case missing
        case strengthDay
        case ride

        public init(dayExists: Bool, isRide: Bool) {
            self = !dayExists ? .missing : (isRide ? .ride : .strengthDay)
        }
    }

    /// Pure decision for the first-set arm. `bankedSeconds` is time this day banked earlier
    /// (`TrainingDay.durationSeconds` on a still-planned day, from a take-over or a reopen that
    /// couldn't claim the slot); the new state resumes from it, with the time away since the
    /// day's last logged set (`lastActivity`) recorded as a pause so the "between sets"
    /// analytics don't read it as rest. `slotHolder` is what the stored state's day is: `.missing`
    /// when it no longer exists (a stale slot, simply replaced), else a strength day or a ride.
    public static func armOnFirstSet(
        storedState: ActiveWorkoutState?, forDayID dayID: UUID, bankedSeconds: TimeInterval?,
        lastActivity: Date? = nil, slotHolder: SlotHolder, now: Date
    ) -> FirstSetArm {
        let away: [ActiveWorkoutState.PauseSpan] = bankedSeconds != nil
            ? lastActivity.map { [ActiveWorkoutState.PauseSpan(start: min($0, now), end: now)] } ?? []
            : []
        let fresh = ActiveWorkoutState(
            dayId: dayID, accumulated: max(0, bankedSeconds ?? 0), runningSince: now, pauses: away
        )
        guard let storedState else { return .start(fresh) }
        if storedState.dayId == dayID { return .alreadyArmed }
        switch slotHolder {
        case .missing: return .start(fresh)
        case .ride: return .leaveForRide
        case .strengthDay: return .takeOver(fresh, displaced: storedState)
        }
    }
}
