import Foundation

/// Maps a target RPE and rep count to a fraction of 1RM, using the standard RTS/Helms
/// reps-in-reserve chart.
///
/// The chart is organised so every diagonal (same reps-to-failure) holds the same %1RM: dropping
/// one RPE has the same effect as adding one rep. We exploit that — the load depends only on the
/// **estimated reps to failure** `e = reps + (10 − RPE)` (RIR = 10 − RPE). One lookup table indexed
/// by `e`, with linear interpolation for fractional RPE (e.g. 7.5) and clamping at the ends.
///
/// Pure value type (`nonisolated enum`), like `WeightSuggestion` / `PhysiologyResolver` — directly testable.
nonisolated public enum RPETable {

    /// %1RM (as a fraction) for `e` = reps-to-failure = 1, 2, 3, …
    /// Index 0 ⇒ e = 1. Published RTS values for e 1–10; from e = 11 on a straight continuation
    /// (2.2 to 2.3 points per rep), which lies above the published chart's 0.707, 0.680, 0.653,
    /// 0.626, 0.599 (issue #667). Documented in `docs/interchange/calculation-rules.md`.
    private static let fractionsByRepsToFailure: [Double] = [
        1.000, 0.955, 0.922, 0.892, 0.863, 0.837, 0.811, 0.786, 0.762, 0.739,
        0.716, 0.694, 0.672, 0.650, 0.628
    ]

    public static let minRPE = 6.0
    public static let maxRPE = 10.0

    /// Fraction of 1RM for `reps` at `rpe`. Returns 0 for non-positive reps.
    public static func fraction(reps: Int, rpe: Double) -> Double {
        guard reps > 0 else { return 0 }
        let clampedRPE = min(max(rpe, minRPE), maxRPE)
        // Estimated reps to failure (can be fractional via the RPE term).
        let repsToFailure = Double(reps) + (10.0 - clampedRPE)
        return fraction(forRepsToFailure: repsToFailure)
    }

    /// The reps to failure (`reps` + 10 − RPE) the table reads for `reps` at `rpe`, with the same
    /// clamping as `fraction(reps:rpe:)`: RPE to 6–10, the result to 1–15. `LoadCurve` bends the
    /// table along it.
    static func repsToFailure(reps: Int, rpe: Double) -> Double {
        let clampedRPE = min(max(rpe, minRPE), maxRPE)
        return min(max(Double(reps) + (10.0 - clampedRPE), 1.0), Double(fractionsByRepsToFailure.count))
    }

    /// Interpolated fraction for a (possibly fractional) reps-to-failure value, clamped to the table.
    private static func fraction(forRepsToFailure repsToFailure: Double) -> Double {
        let table = fractionsByRepsToFailure
        guard !table.isEmpty else { return 0 }
        let clamped = min(max(repsToFailure, 1.0), Double(table.count))
        let lowerIndex = Int(clamped.rounded(.down)) - 1            // 0-based
        let upperIndex = min(lowerIndex + 1, table.count - 1)
        let lower = table[lowerIndex]
        let upper = table[upperIndex]
        let interpolation = clamped - clamped.rounded(.down)
        return lower + (upper - lower) * interpolation
    }
}
