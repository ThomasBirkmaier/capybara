import Foundation

/// Issue #828: "Skip interval" sits beside Pause on the live ride, and a tap meant for something
/// else (the first tap after coming back from another app, a sweaty finger next to Pause) once
/// ended 20 minutes of threshold after 14 without the rider noticing; the 5 s Undo had long gone.
/// So every skip asks first (like every other action in a session that throws training away), a
/// tap right after the app comes back counts for nothing, and the summary names every segment the
/// rider skipped.
nonisolated public enum RideSkipGuard {

    /// A tap on "Skip interval" this soon after the app came back to the screen is ignored: it is
    /// most likely the tap that woke the screen, landing before the rider has looked.
    public static let wakeGrace: TimeInterval = 1.5

    public enum Response: Equatable, Sendable {
        /// Do nothing.
        case ignore
        /// Ask the rider before skipping.
        case confirm
    }

    /// What a tap on "Skip interval" at `now` does, with the app back on the screen since
    /// `activeSince` (nil when unknown): however much of the segment is left, it asks first.
    public static func response(at now: Date, activeSince: Date?) -> Response {
        if let activeSince {
            let since = now.timeIntervalSince(activeSince)
            if since >= 0, since < wakeGrace { return .ignore }
        }
        return .confirm
    }

    /// One segment the rider skipped.
    public struct Skipped: Equatable, Sendable {
        /// Index into the planned segments.
        public let index: Int
        /// The ride's elapsed time at the skip, in seconds.
        public let skippedAt: TimeInterval
        /// How long the segment ran, and how long it was planned for, in seconds.
        public let ridden: TimeInterval
        public let planned: Int

        public init(index: Int, skippedAt: TimeInterval, ridden: TimeInterval, planned: Int) {
            self.index = index
            self.skippedAt = skippedAt
            self.ridden = ridden
            self.planned = planned
        }
    }

    /// Every segment the rider skipped by `elapsed`, oldest first. A segment cut short by ending
    /// the ride, and those never reached, are not skips of the rider and are left out.
    public static func skipped(planned: [Int], skips: [TimeInterval], at elapsed: TimeInterval) -> [Skipped] {
        RideTimeline.position(planned: planned, skips: skips, at: elapsed).laps
            .filter(\.skipped)
            .map {
                Skipped(
                    index: $0.index, skippedAt: $0.end, ridden: $0.seconds,
                    planned: planned.indices.contains($0.index) ? planned[$0.index] : 0
                )
            }
    }
}
