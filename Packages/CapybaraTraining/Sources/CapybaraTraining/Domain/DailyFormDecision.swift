import Foundation

/// What the athlete did with an exercise's day-form suggestion (issue #511). Persisted as
/// `PlannedExercise.dailyFormDecisionRawValue` (issue #543) so the choice survives a relaunch
/// in the middle of a workout; read through `PlannedExercise.dailyFormDecision`.
nonisolated public enum DailyFormDecision: String, CaseIterable, Codable, Sendable {
    /// "Take it": the open sets carry the suggested weights.
    case accepted
    /// "No": the planned weights stay.
    case dismissed
}
