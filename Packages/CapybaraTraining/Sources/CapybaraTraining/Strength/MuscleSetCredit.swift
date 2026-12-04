import Foundation

/// How much one hard set counts for each muscle (issue #862), the same for Claude and the app:
/// a muscle the exercise trains directly counts the set fully (1), any other muscle with a share
/// of at least 15 % counts it half (0.5), and smaller shares count nothing. This follows the way
/// set recommendations per muscle (10–20 hard sets a week) are meant: direct sets in full,
/// indirect ones in half.
///
/// The direct muscles are the catalog's own choice where it names them
/// (`ExerciseCatalog.directMuscleOverrides`, e.g. quads and glutes for every squat), otherwise
/// the muscle with the largest share plus every muscle with a share of at least 35 %. Shares are
/// read relative to their sum, so they need not add up to 1.
nonisolated public enum MuscleSetCredit {

    /// A share at or above this makes a muscle direct under the general rule.
    public static let directShareMinimum = 0.35
    /// A share at or above this makes a muscle that isn't direct count half.
    public static let indirectShareMinimum = 0.15
    /// What a set counts for a muscle trained indirectly.
    public static let indirectCredit = 0.5

    /// Tolerance for the share comparisons, so 0.35 written in a plan isn't missed by rounding.
    static let tolerance = 1e-9

    /// The muscles `shares` trains directly: `override` restricted to muscles with a share of at
    /// least `indirectShareMinimum` (an athlete may have edited the shares), when that leaves
    /// any; otherwise the largest share (all of them on a tie) and every share of at
    /// least `directShareMinimum`. Empty without any positive share.
    public static func directMuscles(
        shares: [MuscleGroup: Double], override: Set<MuscleGroup>? = nil
    ) -> Set<MuscleGroup> {
        let normalized = normalize(shares)
        guard let largest = normalized.values.max() else { return [] }
        if let override {
            let named = override.filter { (normalized[$0] ?? 0) >= indirectShareMinimum - tolerance }
            if !named.isEmpty { return named }
        }
        return Set(normalized.compactMap { muscle, share in
            share >= largest - tolerance || share >= directShareMinimum - tolerance ? muscle : nil
        })
    }

    /// What one hard set of an exercise with `shares` counts per muscle: 1 for the direct
    /// muscles, `indirectCredit` for every other share of at least `indirectShareMinimum`.
    /// Muscles that count nothing are left out.
    public static func credits(
        shares: [MuscleGroup: Double], override: Set<MuscleGroup>? = nil
    ) -> [MuscleGroup: Double] {
        let direct = directMuscles(shares: shares, override: override)
        var result: [MuscleGroup: Double] = [:]
        for (muscle, share) in normalize(shares) {
            if direct.contains(muscle) {
                result[muscle] = 1
            } else if share >= indirectShareMinimum - tolerance {
                result[muscle] = indirectCredit
            }
        }
        return result
    }

    /// The credits of a stored exercise, with the catalog's direct muscles for a built-in.
    public static func credits(for exercise: Exercise) -> [MuscleGroup: Double] {
        credits(
            shares: exercise.muscleShares,
            override: ExerciseCatalog.directMuscleOverride(catalogKey: exercise.catalogKey)
        )
    }

    /// The positive shares divided by their sum; empty when there is none.
    static func normalize(_ shares: [MuscleGroup: Double]) -> [MuscleGroup: Double] {
        let positive = shares.filter { $0.value > 0 }
        let total = positive.values.reduce(0, +)
        guard total > 0 else { return [:] }
        return positive.mapValues { $0 / total }
    }
}
