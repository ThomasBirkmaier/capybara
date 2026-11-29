import Foundation

/// The work that follows a save (Claude export, calendar sync) waits while a strength session or
/// a ride is open (performance review H2): every logged set saves, and rebuilding the export or
/// walking every calendar entry after each one costs main-thread time exactly while the rest
/// timer and the now card should run smoothly. The slots are the two `@AppStorage` strings the
/// session screens write (`ActiveWorkoutState`, `ActiveRideState`); empty means closed.
nonisolated public enum OpenSessionSlots {
    public static func isAnyOpen(workoutRaw: String, rideRaw: String) -> Bool {
        !workoutRaw.isEmpty || !rideRaw.isEmpty
    }

    public static func isAnyOpen(in defaults: UserDefaults) -> Bool {
        isAnyOpen(
            workoutRaw: defaults.string(forKey: ActiveWorkoutState.storageKey) ?? "",
            rideRaw: defaults.string(forKey: ActiveRideState.storageKey) ?? ""
        )
    }
}

/// Which calendar-linked days a sync walks (performance review H2). After a save only the recent
/// past and the future can have changed in a way the calendar shows — a finished, skipped or
/// moved session; on launch and on returning to the foreground every linked day is checked, so
/// an older day reopened or edited still catches up.
nonisolated public enum CalendarSyncScope: Equatable, Sendable {
    /// Days from `recentDays` before today on.
    case recent
    /// Every day with a linked event.
    case all

    public static let recentDays = 14

    /// The earliest day date the scope covers; `nil` for `.all`.
    public func cutoff(now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .all:
            return nil
        case .recent:
            let today = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -Self.recentDays, to: today) ?? today
        }
    }

    /// The wider of two scopes, for syncs asked for while one was waiting.
    public func merged(with other: CalendarSyncScope?) -> CalendarSyncScope {
        other == .all ? .all : self
    }
}
