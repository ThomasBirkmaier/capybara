import Foundation

/// Pure math for the hold-and-drag reorder's floating card (issue #289), style-matched to
/// `CardSnapResolver`/`ExerciseReorder`: no SwiftUI dependency, so the feel of the drag is
/// testable headlessly. All three functions share the same `delta`/`threshold` shape — `delta`
/// is the drag translation measured relative to the current swap baseline, `threshold` is
/// `SnapCardStack.swapThresholdFraction` (0.35) × the lifted card's measured height — but answer
/// different questions: `step` is the discrete swap decision, `visualOffset` is how far the
/// lifted card should float, `nudgeFraction` is how far a neighbor should ease toward the slot
/// it would take.
nonisolated public enum ReorderDrag {

    /// The discrete swap decision: `+1` once `delta` clears `threshold` on the downward side,
    /// `-1` once it clears `-threshold` on the upward side, `nil` while still inside the deadzone
    /// — exact-threshold is `nil` (strict `>`/`<`, matching the swap gesture's existing behavior
    /// pre-#289). A non-positive `threshold` (no valid measured card height yet) never steps.
    public static func step(delta: Double, threshold: Double) -> Int? {
        guard threshold > 0 else { return nil }
        if delta > threshold { return 1 }
        if delta < -threshold { return -1 }
        return nil
    }

    /// How far the lifted card should float, in points: 1:1 with the finger up to `threshold`,
    /// then damped to 0.25× beyond it. The damping doubles as end-of-list rubber-banding — when
    /// there's no further slot to swap into (`ExerciseReorder.moved` returns nil at either end of
    /// the list), the drag keeps going past `threshold` but the card only creeps, reading as
    /// resistance rather than teleporting off past its neighbor. A successful swap resets the
    /// baseline (`SnapCardStack.swapBaseline`), so `delta` returns near 0 and the float relaxes
    /// back with it. A non-positive `threshold` means no valid measured card height, so nothing
    /// should float yet — returns 0.
    public static func visualOffset(delta: Double, threshold: Double) -> Double {
        guard threshold > 0 else { return 0 }
        let magnitude = abs(delta)
        let sign: Double = delta < 0 ? -1 : 1
        let within = min(magnitude, threshold)
        let beyond = max(magnitude - threshold, 0)
        return sign * (within + beyond * 0.25)
    }

    /// How far along a neighbor has eased toward the slot the lifted card would take if the drag
    /// committed right now: `delta / threshold`, clamped to −1…1. `SnapCardStack` scales this by
    /// its neighbor-nudge cap (16pt) to get the actual offset. A non-positive `threshold` means no
    /// valid measured card height, so nothing should nudge yet — returns 0.
    public static func nudgeFraction(delta: Double, threshold: Double) -> Double {
        guard threshold > 0 else { return 0 }
        return min(max(delta / threshold, -1), 1)
    }
}
