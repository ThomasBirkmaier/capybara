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
    /// - Start: `resolvedStart(startedAt:latestCompletedAt:durationSeconds:)` rounded to the
    ///   nearest 5 minutes, minus `preBuffer`.
    /// - End: the day's latest `LoggedSet.completedAt` plus `postBuffer` — the real finish, left
    ///   UNROUNDED; when no set carries a `completedAt` (nothing was logged, or the day is old
    ///   enough that only the fallback start above could be resolved), `resolvedStart +
    ///   durationSeconds` instead — there is no logged finish moment to buffer past, so none is
    ///   added.
    ///
    /// Rounding the start UP (2:30 or later past the earlier 5-minute mark) can push it past an
    /// otherwise-unbuffered end on a short session — e.g. `startedAt` 10:04:00, `latestCompletedAt`
    /// 10:04:30: the start rounds to 10:05:00 while the end stays 10:04:30. `EventKit` (PASS B)
    /// rejects an event whose end precedes its start, so this can never be allowed to reach the
    /// caller — the end is clamped UP to the (already buffered) start rather than the start
    /// clamped down to the end: the rounding/pre-buffer math exists specifically to pad the
    /// calendar entry around the real activity, and un-rounding the start to rescue a few seconds
    /// would defeat that padding for exactly the sessions short enough to need it least. The
    /// clamp only ever fires on a session shorter than the rounding could distort — any real
    /// training day's own `postBuffer`-widened end already clears it.
    ///
    /// `preBuffer`/`postBuffer` are inputs rather than a package-owned default: the Settings rows
    /// that let the athlete tune them are PASS B's.
    public static func times(
        startedAt: Date?, latestCompletedAt: Date?, durationSeconds: Double?,
        preBuffer: TimeInterval, postBuffer: TimeInterval
    ) -> Times? {
        guard let start = resolvedStart(
            startedAt: startedAt, latestCompletedAt: latestCompletedAt, durationSeconds: durationSeconds
        ) else { return nil }
        let bufferedStart = roundedToNearestFiveMinutes(start).addingTimeInterval(-preBuffer)
        let candidateEnd: Date
        if let latestCompletedAt {
            candidateEnd = latestCompletedAt.addingTimeInterval(postBuffer)
        } else if let durationSeconds {
            candidateEnd = start.addingTimeInterval(durationSeconds)
        } else {
            candidateEnd = bufferedStart
        }
        return Times(start: bufferedStart, end: max(candidateEnd, bufferedStart))
    }

    /// Rounds to the nearest 5-minute mark (30s and above rounds up), independent of calendar/
    /// time-zone — pure interval arithmetic against the reference date.
    private static func roundedToNearestFiveMinutes(_ date: Date) -> Date {
        let stepSeconds: TimeInterval = 5 * 60
        let epoch = date.timeIntervalSinceReferenceDate
        let rounded = (epoch / stepSeconds).rounded() * stepSeconds
        return Date(timeIntervalSinceReferenceDate: rounded)
    }
}
