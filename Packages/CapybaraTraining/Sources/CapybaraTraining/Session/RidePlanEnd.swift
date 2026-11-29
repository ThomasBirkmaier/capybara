import Foundation

/// Review R-7 (Thomas' decision 2026-11-25): a planned ride pauses exactly where its plan ends,
/// with the screen on or locked. The ride screen used to decide it on its own tick, which stands
/// still with the screen locked, so a locked ride ran on past its plan. The sensor hub, which
/// ticks with every device notification, now asks this as well; the screen's summary follows
/// once it is back.
nonisolated public enum RidePlanEnd {
    /// `state` paused at the moment the plan ran out (a pause by hand, so coming back to the
    /// screen doesn't resume it), or nil while the plan runs, without a plan, or already paused.
    /// `planned` are the segment lengths, `skips` the ride's skips.
    public static func paused(
        _ state: ActiveWorkoutState, planned: [Int], skips: [TimeInterval], at now: Date
    ) -> ActiveWorkoutState? {
        guard let runningSince = state.runningSince, !planned.isEmpty else { return nil }
        let elapsed = state.elapsed(at: now)
        let position = RideTimeline.position(planned: planned, skips: skips, at: elapsed)
        guard position.isFinished else { return nil }
        let over = max(0, elapsed - position.segmentStart)
        // A ride resumed after its plan had ended already stops where it was resumed.
        return state.paused(at: max(runningSince, now.addingTimeInterval(-over)), byHand: true)
    }
}
