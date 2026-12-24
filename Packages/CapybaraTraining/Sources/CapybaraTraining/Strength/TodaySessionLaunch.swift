import Foundation

/// Where "Start today's session" lands (issue #1093): the action the Lock Screen, Control Center,
/// the Action button, Siri and Shortcuts run, and the Lock Screen widget's tap. It opens the app
/// on a session and stops at its start button: it never starts a stopwatch or logs anything.
///
/// The session under way comes first, whatever its day, so the action never strands a paused
/// session behind another; then the session planned for today in the running block that starts
/// first, by planned start time with sessions without one after, in the Today tab's order
/// (`TodayOverview`) on a tie: the same session the Lock Screen widget names
/// (`WeekSnapshot.nextSession`). Without either, the Today tab, which shows what was missed and
/// what comes next. Pure over lightweight candidates, so it is unit-testable; the app
/// maps its `TrainingDay`s and the two session slots in (`TodaysSessionOpener`).
nonisolated public enum TodaySessionLaunch {
    /// One day of the running block, as the choice needs it.
    public struct Candidate: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var status: TrainingDayStatus
        public var isCycling: Bool
        /// `TrainingDay.startedAt != nil`: the session has begun.
        public var hasBegun: Bool
        /// `TrainingDay.scheduledStartMinute`.
        public var startMinute: Int?

        public init(
            id: UUID, date: Date, status: TrainingDayStatus, isCycling: Bool, hasBegun: Bool,
            startMinute: Int? = nil
        ) {
            self.id = id
            self.date = date
            self.status = status
            self.isCycling = isCycling
            self.hasBegun = hasBegun
            self.startMinute = startMinute
        }
    }

    /// What the action opens.
    public enum Target: Equatable, Sendable {
        /// The session `dayID`. `readyToRide`: a ride not yet begun, whose ride screen opens ready
        /// to start, as the day's "Start ride" opens it (issue #485).
        case session(dayID: UUID, readyToRide: Bool)
        /// The Today tab: nothing under way and nothing left to do today.
        case today
    }

    /// The target as of `today`.
    /// - Parameters:
    ///   - underWay: the day ids the two session slots (stopwatch and ride) point at, nil for an
    ///     empty slot, in that order.
    ///   - liveDayIDs: every training day that still exists; a slot pointing at a deleted day
    ///     doesn't count.
    ///   - runningBlockDays: the running block's days, empty without one.
    public static func target(
        underWay: [UUID?], liveDayIDs: Set<UUID>, runningBlockDays: [Candidate],
        today: Date = Date(), calendar: Calendar = .current
    ) -> Target {
        if let running = underWay.compactMap({ $0 }).first(where: { liveDayIDs.contains($0) }) {
            return .session(dayID: running, readyToRide: false)
        }
        let overview = TodayOverview.overview(
            days: runningBlockDays.map {
                TodayOverview.Candidate(id: $0.id, date: $0.date, status: $0.status, isCycling: $0.isCycling)
            },
            today: today, calendar: calendar
        )
        // Today's order, then the planned start time first, as the widget picks its session.
        let todays = overview.today.compactMap { id in runningBlockDays.first { $0.id == id } }
        let first = todays.enumerated().min { lhs, rhs in
            let left = lhs.element.startMinute ?? Int.max
            let right = rhs.element.startMinute ?? Int.max
            return left != right ? left < right : lhs.offset < rhs.offset
        }?.element
        guard let day = first else { return .today }
        return .session(dayID: day.id, readyToRide: day.isCycling && !day.hasBegun)
    }
}
