import Foundation

/// Computes the suggested working-weight range for a main lift from its 1RM, the planned reps and
/// the target RPE: a Min./Max. band around the load implied by RPE and 1RM, widened by ±x%.
///
/// Pure value type (`nonisolated enum`); the UI passes the date-effective 1RM resolved via
/// `PhysiologyResolver`.
nonisolated public enum WeightSuggestion {

    /// Half-width of the suggested band, as a fraction of the midpoint (the "x%"). ±2.5 %.
    /// Stays `public` (rather than internal) because it backs the default argument value of the
    /// public `range(...)` — a default expression must be at least as visible as the API it backs.
    public static let defaultBandPercent = 0.025
    /// Display weights are rounded to the nearest plate step.
    public static let plateIncrement = 0.5

    public struct Range: Equatable, Sendable {
        public var min: Double
        public var mid: Double
        public var max: Double

        public init(min: Double, mid: Double, max: Double) {
            self.min = min
            self.mid = mid
            self.max = max
        }
    }

    /// Midpoint working weight = 1RM × %1RM(reps, RPE) under `curve` (the athlete's
    /// `LoadCurve`, issue #734; the chart by default), for a set after `priorSets` sets of the
    /// same exercise that day (issue #1091: the same RPE later in the day means less weight).
    /// Returns 0 when inputs are unusable.
    static func midpoint(
        oneRM: Double, reps: Int, targetRPE: Double, curve: LoadCurve = .standard, priorSets: Int = 0
    ) -> Double {
        guard oneRM > 0, reps > 0 else { return 0 }
        return oneRM * curve.fraction(reps: reps, rpe: targetRPE, priorSets: priorSets)
    }

    /// Suggested (min, mid, max) range, each value snapped to the nearest loadable weight
    /// (`increment` = the user's smallest plate step, e.g. 2.5 kg). Returns nil when no 1RM is
    /// available or inputs are unusable (caller falls back to manual / free entry). A row without
    /// a target RPE (0) gets no range either: `RPETable` would read it as RPE 6 and suggest a
    /// weight for an effort nobody planned. `curve` is the lift's `LoadCurve` (issue #734);
    /// `priorSets` the sets of the same exercise before this one that day (issue #1091).
    public static func range(
        oneRM: Double?,
        reps: Int,
        targetRPE: Double,
        bandPercent: Double = defaultBandPercent,
        increment: Double = plateIncrement,
        curve: LoadCurve = .standard,
        priorSets: Int = 0
    ) -> Range? {
        guard let oneRM, oneRM > 0, reps > 0, targetRPE > 0 else { return nil }
        let mid = midpoint(oneRM: oneRM, reps: reps, targetRPE: targetRPE, curve: curve, priorSets: priorSets)
        guard mid > 0 else { return nil }
        return Range(
            min: rounded(mid * (1 - bandPercent), to: increment),
            mid: rounded(mid, to: increment),
            max: rounded(mid * (1 + bandPercent), to: increment)
        )
    }

    /// Rounds to the nearest plate increment.
    public static func rounded(_ weight: Double, to increment: Double = plateIncrement) -> Double {
        guard increment > 0 else { return weight }
        return (weight / increment).rounded() * increment
    }
}
