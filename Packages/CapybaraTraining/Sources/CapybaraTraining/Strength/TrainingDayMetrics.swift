import Foundation

/// Pure per-day aggregates for strength logging: total tonnage split by main lift vs. accessory.
/// `nonisolated enum` so it is directly unit-testable; the view/day aggregates map their
/// `PlannedExercise`s to `[ExerciseResult]` and call in.
///
/// Granularity: an exercise result carries its **performed sets** (per-set logging) — the
/// standalone model has no legacy exercise-level actual* fields, so every result is built from
/// `LoggedSet` rows.
nonisolated enum TrainingDayMetrics {

    /// One performed set: reps × weight, optional RPE. `weight == nil` marks a set that only
    /// carries planned volume — it contributes no tonnage.
    struct SetResult: Equatable, Sendable {
        var reps: Int
        var weight: Double?
        var rpe: Double?

        init(reps: Int, weight: Double?, rpe: Double?) {
            self.reps = reps
            self.weight = weight
            self.rpe = rpe
        }
    }

    /// The logged outcome of one exercise, reduced to the values the aggregates need.
    struct ExerciseResult: Equatable, Sendable {
        var sets: [SetResult]
        var isMainLift: Bool

        init(sets: [SetResult], isMainLift: Bool) {
            self.sets = sets
            self.isMainLift = isMainLift
        }
    }

    /// Σ reps · weight over all performed sets of all exercises.
    static func tonnage(_ results: [ExerciseResult]) -> Double {
        results.reduce(0) { total, result in
            total + result.sets.reduce(0) { sum, set in
                guard let weight = set.weight else { return sum }
                return sum + Double(set.reps) * weight
            }
        }
    }

    // MARK: - Per-class aggregates (main lifts vs. the rest)

    /// Mean logged RPE over one class's sets (`isMainLift` selects main lifts or everything
    /// else). Sets without a logged RPE are excluded from the average; no rated set ⇒ nil —
    /// the progression chart draws a gap, never a zero.
    static func averageRPE(_ results: [ExerciseResult], mainLift: Bool) -> Double? {
        let rated = results.filter { $0.isMainLift == mainLift }
            .flatMap(\.sets)
            .compactMap(\.rpe)
        guard !rated.isEmpty else { return nil }
        return rated.reduce(0, +) / Double(rated.count)
    }

    /// Mean logged RPE over EVERY set regardless of main-lift/accessory class — issue #392's
    /// per-day bottom line (`CalendarEventContent`), as opposed to the split-by-class average. Sets without a logged RPE are excluded; no
    /// rated set anywhere ⇒ nil.
    static func averageRPE(_ results: [ExerciseResult]) -> Double? {
        let rated = results.flatMap(\.sets).compactMap(\.rpe)
        guard !rated.isEmpty else { return nil }
        return rated.reduce(0, +) / Double(rated.count)
    }

    /// Σ reps · weight over one class's tonnage-bearing sets. A class without a single
    /// weighted set ⇒ nil, never zero — non-loaded (bodyweight/time) sets carry a nil weight
    /// and can't anchor a tonnage point on their own.
    static func tonnage(_ results: [ExerciseResult], mainLift: Bool) -> Double? {
        let weighted = results.filter { $0.isMainLift == mainLift }
            .flatMap(\.sets)
            .compactMap { set in set.weight.map { (reps: set.reps, weight: $0) } }
        guard !weighted.isEmpty else { return nil }
        return weighted.reduce(0) { $0 + Double($1.reps) * $1.weight }
    }
}
