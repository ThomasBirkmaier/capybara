import Foundation

/// Restores the minimize/peek design's load-bearing invariant — "a peeked `ActiveWorkoutState`
/// is always paused" — after a force-quit/crash left it running forever (issue #319). The pause
/// is normally stamped on the training sheet's `workoutRoute → nil` transition
/// (`RootTabView.onChange`), which never fires for a crash, and `workoutRoute` itself is
/// in-memory only, so it can't fire late on relaunch either. Left un-normalized,
/// `SessionPeekBar`'s single non-ticking `elapsed(at:)` read (deliberately not a `TimelineView` —
/// see the issue's product decision) shows a number that already includes the dead
/// phone-in-pocket span and then freezes while the true elapsed time keeps climbing underneath.
///
/// Pausing at `now` (the naive version) is wrong: it folds the ENTIRE dead span into
/// `accumulated`, which is the exact dishonesty the issue objects to. There is no crash
/// timestamp, so this anchors the pause at the last thing the app actually recorded — the
/// latest `LoggedSet.completedAt` among the day's sets — clamped into `[runningSince, now]`
/// since persisted/decoded data (and a caller-supplied anchor) is never trusted blindly. With no
/// anchor at all (a day with no completed set) it falls back to `runningSince` itself, so the
/// orphaned segment contributes zero rather than guessing.
///
/// This deliberately UNDERCOUNTS the true tail between the last logged set and the crash — the
/// conservative direction, and the right trade: an under-reported duration is a small inaccuracy,
/// an over-reported one would silently poison `SessionStatsStrip` and the finish analytics.
nonisolated public enum CrashedSessionNormalizer {
    /// `state` unchanged if `nil` or already paused (delegates to `ActiveWorkoutState.paused(at:)`,
    /// itself a no-op on an already-paused state, so this is idempotent too). Otherwise, paused at
    /// `anchor` clamped into `[runningSince, now]`, falling back to `runningSince` — contributing
    /// zero for the orphaned segment — when `anchor` is `nil`.
    ///
    /// The first set's marker is evidence too: the stopwatch showed `firstSetElapsed` when that
    /// set was logged, so the pause is never earlier than that moment. Without it a first set
    /// that was reopened or deleted again (no `completedAt` left to anchor at) threw the whole
    /// run away and left the marker later than the stopwatch.
    public static func normalize(state: ActiveWorkoutState?, anchor: Date?, now: Date) -> ActiveWorkoutState? {
        guard let state, let runningSince = state.runningSince else { return state }
        let lowerBound = min(runningSince, now)
        let upperBound = max(runningSince, now)
        var evidence = anchor ?? runningSince
        if let firstSet = state.firstSetElapsed, firstSet > state.accumulated {
            evidence = max(evidence, runningSince.addingTimeInterval(firstSet - state.accumulated))
        }
        let clampedAnchor = min(max(evidence, lowerBound), upperBound)
        return state.paused(at: clampedAnchor)
    }
}
