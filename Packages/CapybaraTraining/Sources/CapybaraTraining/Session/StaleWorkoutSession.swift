import Foundation

/// Detects a stranded minimized-session slot (issue #254). The Start-tab peek bar (issue #178)
/// surfaces a paused/running `ActiveWorkoutState`, but that state references its session by
/// `dayId` only. Deleting the owning block cascade-deletes the `TrainingDay`, leaving the state
/// pointing at a day that no longer exists — nothing else validated it, so the peek stayed stuck
/// forever. This pure gate (mirroring `SessionPeekResolver` / `WorkoutStopwatchSlot`) lets the
/// view treat such a state as stale and drop it from `@AppStorage`, so the peek self-heals. It is
/// deliberately keyed on the *missing day* rather than the delete call site, so every teardown
/// path (block delete, profile delete, …) is covered without special-casing.
nonisolated public enum StaleWorkoutSession {
    /// Whether `state`'s `dayId` no longer resolves to a live `TrainingDay`. A `nil` state (no
    /// session at all) is never stale; a present state is stale exactly when its day id is absent
    /// from the currently-live day ids the view supplies.
    public static func isStale(state: ActiveWorkoutState?, liveDayIDs: Set<UUID>) -> Bool {
        guard let state else { return false }
        return !liveDayIDs.contains(state.dayId)
    }
}
