import Foundation

/// Decides whether picking a base exercise for a `.variation` should seed its muscle-distribution
/// rows from the base's `muscleShares`. Three rules gate the seed, all enforced here so the view
/// stays a thin caller:
/// - **Variation-only** — seeding only makes sense for `.variation` exercises (their muscle split
///   is expected to mirror the base lift they derive their 1RM from).
/// - **Seed while empty, never overwrite** — only fires when the current rows are empty, so an
///   athlete's own edits (or a previously seeded/edited split) are never silently replaced by
///   picking a different base.
/// - **Ignore the programmatic `loadOnce` set** — `ExerciseEditScreen.loadOnce()` assigns
///   `baseId = exercise.oneRMBaseExerciseId` once when opening an existing variation for editing;
///   that assignment must not be mistaken for a genuine user pick. Comparing the new base id
///   against the persisted one filters it out: on `loadOnce` they're equal, on a real pick from
///   the base-exercise picker they differ.
nonisolated public enum VariationShareSeed {
    /// Returns the rows to seed `loads` with, or `nil` if no seeding should happen (rows should
    /// be left as-is). `nil` is also returned when the base has no shares to seed from.
    public static func rows(
        isVariation: Bool,
        currentRowsEmpty: Bool,
        newBaseId: UUID?,
        persistedBaseId: UUID?,
        baseShares: [MuscleGroup: Double]
    ) -> [MuscleShareNormalizer.Row]? {
        guard isVariation, currentRowsEmpty, newBaseId != persistedBaseId else { return nil }
        let rows = MuscleShareNormalizer.rows(from: baseShares)
        return rows.isEmpty ? nil : rows
    }
}
