import Foundation

/// How a training cycle progresses from one iteration to the next.
/// Persisted as `TrainingCycle.progressionRawValue` (CloudKit-compatible String); read through
/// `TrainingCycle.progressionType`. The concrete per-iteration deltas live in
/// `ProgressionConfig` (serialized in `TrainingCycle.progressionData`).
nonisolated public enum ProgressionType: String, CaseIterable, Codable, Sendable {
    /// Every iteration repeats the base targets unchanged.
    case none
    /// Add weight each iteration (main lifts: RIR nudges target RPE; accessories: absolute kg).
    case moreWeight
    /// Add sets each iteration.
    case moreSets
    /// Add reps each iteration.
    case moreReps
}
