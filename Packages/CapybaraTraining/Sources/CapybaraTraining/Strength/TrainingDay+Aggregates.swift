import Foundation

/// Set-level aggregate inputs for a day's logged exercises.
public extension TrainingDay {

    /// Maps the day's logged exercises to `TrainingDayMetrics.ExerciseResult`s from their
    /// performed (per-set) rows. An exercise with nothing logged yet contributes an empty result.
    /// Non-loaded exercises (see `SetLoad`) report a nil weight per set, so they
    /// carry no tonnage while their reps/RPE still feed the other aggregates.
    /// Internal (not public — `TrainingDayMetrics` is internal) so every
    /// aggregate shares the exact same mapping.
    internal var exerciseResults: [TrainingDayMetrics.ExerciseResult] {
        sortedExercises.map { exercise in
            let isLoad = exercise.effectiveExercise?.isLoaded ?? true
            return TrainingDayMetrics.ExerciseResult(
                sets: exercise.performedSets.map {
                    .init(reps: $0.reps, weight: isLoad ? $0.weight : nil, rpe: $0.rpe)
                },
                isMainLift: exercise.effectiveExercise?.kind == .mainLift
            )
        }
    }

    /// Total tonnage of the day's logged exercises.
    var loggedTonnage: Double {
        TrainingDayMetrics.tonnage(exerciseResults)
    }
}
