import Foundation

/// Pure mapping from a logged set to how its row renders on a training card (`SetRowView`) —
/// completed (dimmed, the set's own stored values), active (the gradient-outlined row the athlete
/// logs next) or upcoming ("—" unless the athlete already touched its pending values).
///
/// Completion wins over everything else, and ONLY completion: a row that can no longer be logged
/// — a read-only session (History, a finished day in a live block) or a skipped exercise (issue
/// #415) — renders its never-completed rows as upcoming, never as completed. Treating read-only
/// as "everything completed" used to print an unlogged set's stored defaults (e.g. the seeded 10
/// reps) as if they had been performed.
nonisolated public enum SetRowPresentation: Equatable, Sendable {
    case completed
    case active
    case upcoming

    /// - Parameters:
    ///   - isCompleted: `TrainingSessionModel.isCompleted(set)`.
    ///   - isActive: the set is the exercise's lowest open row (`TrainingSessionModel.activeSet`).
    ///   - isLoggable: the row can still be logged — false on a read-only session and on a skipped
    ///     exercise.
    public static func resolve(isCompleted: Bool, isActive: Bool, isLoggable: Bool) -> Self {
        if isCompleted { return .completed }
        guard isLoggable else { return .upcoming }
        return isActive ? .active : .upcoming
    }

    /// Whether a non-completed row shows its pending values instead of "—": the active row always
    /// does, a touched upcoming row keeps what the athlete entered — but only while it can still be
    /// logged. A row that can't (read-only, skipped) was never performed, so pending values left
    /// over from before a finish/skip must not read as logged ones. A completed row reads its
    /// stored values directly and ignores this.
    public func showsPendingValues(isTouched: Bool, isLoggable: Bool) -> Bool {
        guard isLoggable else { return false }
        return self == .active || isTouched
    }
}
