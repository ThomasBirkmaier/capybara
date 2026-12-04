import Foundation

/// The systemic load of a hard set (issue #862): how much it taxes the whole body beyond the
/// muscles it trains, as the exercise's systemic load (`Exercise.strainFactor`, 0.05 for a
/// lateral raise up to 1.0 for a squat) times a weight for how close to failure the set went.
/// Unlike `Strain.setStrain` it doesn't grow with the reps: three heavy triples and three sets of
/// eight at the same RPE cost about the same, and sets below RPE 7 count nothing.
///
///     setLoad = systemicLoad × w(RPE)
///     w = 0 below RPE 7, 0.5 at 7, 0.7 at 8, 0.85 at 9, 1.0 from 9.5, linear in between
///
/// A week's systemic load is the sum over its sets; deadlift 3×3 at RPE 10 is 2.85, a set of
/// lateral raises at RPE 9 0.04.
nonisolated public enum SystemicLoad {

    /// Issue #862: the five levels the exercise page names a systemic load by, after the
    /// concept's anchors (very high: squat, deadlift; high: bench press, rows; moderate: leg press,
    /// pull-ups; low: machine work, curls; very low: lateral raise, calf raise).
    public enum Level: Int, CaseIterable, Comparable, Sendable {
        case veryLow, low, moderate, high, veryHigh

        public static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// The level of a systemic load: very high from 0.9, high from 0.6, moderate from 0.3, low
    /// from 0.1, very low below.
    public static func level(of load: Double) -> Level {
        // A stored value a hair below a bound (0.6 as 0.59999…) still reaches it.
        let value = load + 0.0005
        if value >= 0.9 { return .veryHigh }
        if value >= 0.6 { return .high }
        if value >= 0.3 { return .moderate }
        if value >= 0.1 { return .low }
        return .veryLow
    }

    /// The anchor points of `intensityWeight`, RPE → weight, rising.
    static let weightAnchors: [(rpe: Double, weight: Double)] = [
        (7, 0.5), (8, 0.7), (9, 0.85), (9.5, 1.0)
    ]

    /// How much a set at `rpe` counts: 0 below RPE 7 or without an RPE, 1 from RPE 9.5, linear
    /// between the anchors. Callers pass a done set's logged RPE, or its planned one when none
    /// was logged, as the hard-set count does (`TonnageDistribution.hardSetMinimumRPE`).
    public static func intensityWeight(rpe: Double?) -> Double {
        guard let rpe, let first = weightAnchors.first, rpe >= first.rpe else { return 0 }
        for (lower, upper) in zip(weightAnchors, weightAnchors.dropFirst()) where rpe < upper.rpe {
            let fraction = (rpe - lower.rpe) / (upper.rpe - lower.rpe)
            return lower.weight + fraction * (upper.weight - lower.weight)
        }
        return weightAnchors.last?.weight ?? 1
    }

    /// The systemic load of one set: `systemicLoad × intensityWeight(rpe:)`. A non-positive
    /// load counts nothing.
    public static func setLoad(systemicLoad: Double, rpe: Double?) -> Double {
        guard systemicLoad > 0 else { return 0 }
        return systemicLoad * intensityWeight(rpe: rpe)
    }
}
