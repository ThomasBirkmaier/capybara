import Foundation

/// Which value measured the sets of an exercise that was deleted from the library (issue #1114),
/// so they still tell done from skipped (`LoggedSet.isSkipped`). Raw values are stored; never
/// rename them.
nonisolated public enum DeletedExerciseMeasure: String, Codable, Sendable {
    case weight, time, reps

    init(_ exercise: Exercise) {
        self = exercise.isLoaded ? .weight : exercise.target == .time ? .time : .reps
    }
}
