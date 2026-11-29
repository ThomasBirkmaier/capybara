import Foundation

/// Lifecycle of a single planned exercise within a training day (issue #415) — the exercise-level
/// counterpart of `TrainingDayStatus`. Persisted as `PlannedExercise.statusRawValue`
/// (CloudKit-compatible String); read through `PlannedExercise.status`.
nonisolated public enum PlannedExerciseStatus: String, CaseIterable, Codable, Sendable {
    /// Scheduled/in progress as normal.
    case planned
    /// Skipped for this session — the athlete chose not to train it. Non-destructive: any
    /// already-logged sets are kept, and the exercise can be unskipped.
    case skipped
}
