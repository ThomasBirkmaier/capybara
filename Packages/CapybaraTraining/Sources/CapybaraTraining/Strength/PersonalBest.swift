import Foundation

/// Derives per-rep personal bests (PBs) for an exercise from its full logged history — no
/// schema change, everything computed on demand rather than stored (issue #214).
///
/// PB(r) = the heaviest weight ever logged as *performed* with >= r reps, monotonically
/// non-increasing in r. History spans every block the exercise was ever planned or
/// substituted into: a slot planned as this exercise that was **not** substituted away
/// (`PlannedExercise.plannedSlots` where `loggedExercise == nil`), plus every slot
/// substituted **to** this exercise (`Exercise.substitutedSlots`) — mirroring
/// `PlannedExercise.effectiveExercise`, so a substitution counts for the exercise actually
/// performed, never the one it displaced. "Performed" is `LoggedSet.isSkipped == false`
/// (measurement value > 0). Loaded exercises only (`Exercise.isLoaded`) — bodyweight and
/// `.time` exercises carry no meaningful weight, so their history is always empty.
///
/// Used to prefill the planned weight when adding an exercise that has no effective 1RM
/// (`OneRepMax.effective`) — the PB engine only fills the gap main-lift/variation
/// `WeightSuggestion` leaves for accessories and base-less variations; it never overrides
/// an existing 1RM-derived suggestion.
///
/// MainActor-isolated by the project default since it reads `@Model` objects (mirrors
/// `TonnageDistribution`); the rep-max math itself is pure over value inputs.
public enum PersonalBest {

    /// One performed set's (reps, weight) — the value input to the pure rep-max math, decoupled
    /// from `LoggedSet` so `best(in:reps:)` is trivially testable without a model context.
    public struct Entry: Equatable, Hashable {
        public var reps: Int
        public var weight: Double

        public init(reps: Int, weight: Double) {
            self.reps = reps
            self.weight = weight
        }
    }

    /// The exercise's full logged history as performed (reps, weight) entries, across every
    /// block, in no particular order. Empty for a non-loaded exercise or one with no qualifying
    /// history.
    public static func history(for exercise: Exercise) -> [Entry] {
        guard exercise.isLoaded else { return [] }
        return exercise.effectiveHistorySlots.flatMap { slot in
            slot.performedSets.map { Entry(reps: $0.reps, weight: $0.weight) }
        }
    }

    /// PB(r): the heaviest weight among `entries` logged with reps >= `reps`, or nil when none
    /// qualify. Monotonically non-increasing as `reps` grows — a lower rep target's table always
    /// dominates a higher one's, since its qualifying set is a superset.
    public static func best(in entries: [Entry], reps: Int) -> Double? {
        entries.filter { $0.reps >= reps }.map(\.weight).max()
    }

    /// Convenience: PB(`reps`) directly from `exercise`'s logged history.
    public static func best(for exercise: Exercise, reps: Int) -> Double? {
        best(in: history(for: exercise), reps: reps)
    }

    /// The prefill decision for a newly-planned exercise: when it has no effective 1RM
    /// (`oneRM == nil` — accessories and base-less variations; main lifts/variations that DO
    /// resolve one keep `WeightSuggestion`'s precedence untouched), prefill with the exact PB at
    /// `reps`. Nil when a 1RM already resolves, or when there's no qualifying history — the
    /// planned weight then stays empty, same as today.
    public static func prefillWeight(for exercise: Exercise, reps: Int, oneRM: Double?) -> Double? {
        guard oneRM == nil else { return nil }
        return best(for: exercise, reps: reps)
    }
}

extension Exercise {
    /// Every slot whose performed sets count for this exercise: planned as it and not
    /// substituted away, plus every slot substituted TO it — mirrors
    /// `PlannedExercise.effectiveExercise`. Shared by `PersonalBest` and `ExerciseHistory`.
    var effectiveHistorySlots: [PlannedExercise] {
        plannedSlots.filter { $0.effectiveExercise?.id == id } + substitutedSlots
    }
}
