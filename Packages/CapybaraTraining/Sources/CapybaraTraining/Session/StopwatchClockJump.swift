import Foundation

/// Review R-14: the stopwatch runs on the wall clock (`ActiveWorkoutState.runningSince`), so a
/// time-zone change, a manual change of the time or a network time correction would add or take
/// away ride time. Whoever ticks the running stopwatch (the sensor hub, once a second and with
/// every device notification) compares how far the wall clock moved with how far the monotonic
/// clock moved — a continuous one that keeps counting while the device sleeps
/// (`ContinuousClock`); a mismatch between two close ticks is a jump of the wall clock. The
/// running segment's anchor and the recorded pause spans move by it, so the elapsed time stays
/// what was actually ridden and the pauses keep their place in the ride (FIT-1).
nonisolated public enum StopwatchClockJump {
    /// Ticks further apart than this aren't compared, to stay on the safe side of timer drift.
    public static let maxGap: TimeInterval = 30
    /// Smaller differences are timer jitter, not a jump.
    public static let threshold: TimeInterval = 2

    /// `state` with its running anchor moved by the wall clock's jump between two ticks
    /// `wallDelta` and `monotonicDelta` apart; nil when there is nothing to correct.
    public static func corrected(
        _ state: ActiveWorkoutState, wallDelta: TimeInterval, monotonicDelta: TimeInterval
    ) -> ActiveWorkoutState? {
        guard let runningSince = state.runningSince, monotonicDelta >= 0, monotonicDelta <= maxGap else {
            return nil
        }
        let jump = wallDelta - monotonicDelta
        guard abs(jump) >= threshold else { return nil }
        var adjusted = state
        adjusted.runningSince = runningSince.addingTimeInterval(jump)
        adjusted.pauses = state.pauses.map { span in
            var moved = span
            moved.start = span.start.addingTimeInterval(jump)
            moved.end = span.end?.addingTimeInterval(jump)
            return moved
        }
        return adjusted
    }
}
