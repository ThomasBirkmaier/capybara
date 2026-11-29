import Foundation

/// What kind of session a `TrainingDay` holds (issue #446). Persisted as
/// `TrainingDay.sessionTypeRaw`, read through `TrainingDay.sessionType`; a missing or unknown raw
/// value reads as `.strength`, so every day stored before cycling existed stays a strength day
/// with no migration.
///
/// A day is either one or the other: a strength day carries `PlannedExercise`s, a cycling day
/// carries `rideSegments`. Strength and a ride on the same date are two days.
nonisolated public enum SessionType: String, CaseIterable, Codable, Sendable {
    case strength
    case cycling
}
