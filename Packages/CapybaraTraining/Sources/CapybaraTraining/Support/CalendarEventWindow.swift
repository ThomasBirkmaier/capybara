import Foundation

/// Resolves the start/end instants of the calendar event PASS B (EventKit, issue #392) creates
/// for a finished/skipped training day. Pure — no SwiftData, no `EventKit` — so
/// `TrainingSessionScreen`/PASS B's own composer feed it plain values read off the day's model
/// (`TrainingDay.startedAt`, `.latestCompletedAt`, `.durationSeconds`).
nonisolated public enum CalendarEventWindow {

    /// The resolved start/end instants — always a well-formed (`start <= end`) pair once
    /// resolution succeeds at all.
    public struct Times: Equatable, Sendable {
        public let start: Date
        public let end: Date

        public init(start: Date, end: Date) {
            self.start = start
            self.end = end
        }
    }

    /// The instant to build the event's start from: the day's own `startedAt` (every day trained
    /// after issue #392 shipped) when it has one; otherwise the fallback for a day finished
    /// before it did (or one whose `startedAt` was cleared by a reopen/skip that never re-armed
    /// the stopwatch) — `latestCompletedAt - durationSeconds`. That fallback lands LATER than the
    /// true start by however long the session sat paused along the way (paused spans aren't kept
    /// past finish, so there is no way to correct for them) — a deliberate, documented
    /// approximation, not a bug. `nil` when neither is available — nothing to build an event
    /// from at all.
    public static func resolvedStart(
        startedAt: Date?, latestCompletedAt: Date?, durationSeconds: Double?
    ) -> Date? {
        if let startedAt { return startedAt }
        guard let latestCompletedAt, let durationSeconds else { return nil }
        return latestCompletedAt.addingTimeInterval(-durationSeconds)
    }

    /// The event's start/end instants. `nil` exactly when `resolvedStart` can't resolve a start
    /// at all — the caller's Share action is unavailable rather than guessing.
    ///
    /// The entry shows the real training time, never a planned or estimated length (issue #913):
    /// - Start: `resolvedStart(startedAt:latestCompletedAt:durationSeconds:)` exactly — the moment
    ///   Start was pressed. Not rounded, and no travel time around it.
    /// - End: the day's latest `LoggedSet.completedAt`, the moment the last set was logged; when
    ///   no set carries a `completedAt` (nothing was logged, or the day is old enough that only
    ///   the fallback start above could be resolved), `resolvedStart + durationSeconds` instead.
    ///
    /// The end is clamped up to the start, since `EventKit` rejects an event whose end precedes
    /// its start: a set logged before the stamped start (a take-over that re-armed the stopwatch
    /// after the first sets) could otherwise put the last set before the start.
    public static func times(
        startedAt: Date?, latestCompletedAt: Date?, durationSeconds: Double?
    ) -> Times? {
        guard let start = resolvedStart(
            startedAt: startedAt, latestCompletedAt: latestCompletedAt, durationSeconds: durationSeconds
        ) else { return nil }
        let end: Date
        if let latestCompletedAt {
            end = latestCompletedAt
        } else if let durationSeconds {
            end = start.addingTimeInterval(durationSeconds)
        } else {
            end = start
        }
        return Times(start: start, end: max(end, start))
    }
}
