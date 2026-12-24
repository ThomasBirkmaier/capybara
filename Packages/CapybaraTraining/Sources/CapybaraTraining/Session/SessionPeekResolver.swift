import Foundation

/// Pure gate and status for the "Resume" bar of a session whose screen isn't in sight (issues
/// #178, #1097): leaving the training screen (issue #389: a pop, not a sheet dismiss) pauses the
/// workout instead of ending it, and every tab's root shows a slim bar that leads back to it. The
/// bar shows only when there IS a paused or running session and its screen isn't the one on this
/// tab (it would be redundant chrome there; on another tab it leads back to it).
nonisolated public enum SessionPeekResolver {
    /// Whether the first page of `tab` shows the bar: a stopwatch exists and the session's screen
    /// isn't pushed on this same tab (`sessionTab`, `nil` while no session screen is open).
    public static func shouldShowPeek(state: ActiveWorkoutState?, sessionTab: AppTab?, on tab: AppTab) -> Bool {
        state != nil && sessionTab != tab
    }

    /// What the bar says about the session besides its time.
    public enum Status: Equatable, Sendable {
        /// A strength session: its sets done of all sets, skipped exercises left out.
        case strength(done: Int, total: Int)
        /// A ride: its name.
        case ride(name: String)
    }

    /// The bar's status for `day`, `nil` for a day the bar doesn't lead back to: a ride that is no
    /// longer planned (ridden or skipped, its stopwatch only waiting to be cleared).
    @MainActor
    public static func status(of day: TrainingDay) -> Status? {
        if day.isCycling {
            guard day.status == .planned else { return nil }
            return .ride(name: day.rideName)
        }
        let sets = day.sortedExercises
            .filter { $0.status != .skipped }
            .flatMap(\.sortedLoggedSets)
        return .strength(done: sets.count { TrainingSessionModel.isCompleted($0) }, total: sets.count)
    }
}
