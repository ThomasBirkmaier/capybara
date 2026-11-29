import Foundation

/// Lifecycle of a single training day.
/// Persisted as `TrainingDay.statusRawValue` (CloudKit-compatible String); read through
/// `TrainingDay.status`.
nonisolated public enum TrainingDayStatus: String, CaseIterable, Codable, Sendable {
    /// Scheduled but not yet trained.
    case planned
    /// Trained and logged.
    case completed
    /// Did not take place ("Skipped"). Excluded from tonnage / avg-RPE / duration aggregates.
    case skipped

    public var symbolName: String {
        switch self {
        case .planned:   "circle"
        case .completed: "checkmark.circle.fill"
        case .skipped:   "xmark.circle"
        }
    }
}
