import Foundation

/// Pure countdown math for the `.time`-set hold timer (issue #44): a hold is a `target` duration
/// counted down from `startedAt`. The view drives it from its own clock (a `TimelineView` tick or
/// `Date()` at completion) — this type only turns "now" into elapsed/remaining/finished, so it
/// stays trivially testable without a running timer.
nonisolated public struct HoldCountdown: Equatable, Sendable {
    public let target: TimeInterval
    public let startedAt: Date

    public init(target: TimeInterval, startedAt: Date) {
        self.target = target
        self.startedAt = startedAt
    }

    /// Seconds held so far, clamped to `0...target` — never negative (a `now` before `startedAt`)
    /// and never past the target (a `now` after it finished).
    public func elapsed(at now: Date) -> TimeInterval {
        min(target, max(0, now.timeIntervalSince(startedAt)))
    }

    /// Seconds left to hold, floored at 0.
    public func remaining(at now: Date) -> TimeInterval {
        max(0, target - max(0, now.timeIntervalSince(startedAt)))
    }

    /// True once `now` has reached (or passed) `startedAt + target`.
    public func isFinished(at now: Date) -> Bool {
        now.timeIntervalSince(startedAt) >= target
    }
}
