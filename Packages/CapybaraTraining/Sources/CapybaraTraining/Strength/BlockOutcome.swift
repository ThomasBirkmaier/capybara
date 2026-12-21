import Foundation

/// How an earlier block went, as the ring in its row of the earlier blocks shows it (issue #997):
/// its sessions split into strength trained, rides trained, missed and skipped, and those still
/// to come. The sessions are read as `BlockWeekStrip` reads them, so a ride started from the
/// Ride tab that never got going counts nowhere.
///
/// Missed means planned and left open before the block's last trained or skipped day. The days
/// after it were dropped, not missed: closing a block leaves the days it never reached planned,
/// and so does starting the next block while this one is still open. They stay open, like the
/// sessions still to come of a block that hasn't ended yet.
nonisolated public enum BlockOutcome {

    public struct Counts: Equatable, Sendable {
        public var strengthDone: Int
        public var ridesDone: Int
        public var missed: Int
        public var skipped: Int
        /// Planned sessions on or after the block's last trained or skipped day.
        public var open: Int

        public init(strengthDone: Int = 0, ridesDone: Int = 0, missed: Int = 0, skipped: Int = 0, open: Int = 0) {
            self.strengthDone = strengthDone
            self.ridesDone = ridesDone
            self.missed = missed
            self.skipped = skipped
            self.open = open
        }

        /// Every counted session, the open ones included: the whole ring.
        public var total: Int { strengthDone + ridesDone + missed + skipped + open }
    }

    public static func counts(sessions: [BlockWeekStrip.Session], calendar: Calendar = .current) -> Counts {
        let counted = sessions.filter { !$0.isAbandonedRide }
        let cutOff = counted.filter { $0.status != .planned }.map { calendar.startOfDay(for: $0.date) }.max()
        var counts = Counts()
        for session in counted {
            switch session.status {
            case .completed:
                if session.kind == .ride { counts.ridesDone += 1 } else { counts.strengthDone += 1 }
            case .skipped:
                counts.skipped += 1
            case .planned:
                if let cutOff, calendar.startOfDay(for: session.date) < cutOff {
                    counts.missed += 1
                } else {
                    counts.open += 1
                }
            }
        }
        return counts
    }
}

extension BlockOutcome {
    /// The counts of `block`.
    @MainActor
    public static func counts(block: TrainingBlock, calendar: Calendar = .current) -> Counts {
        counts(sessions: block.allDays.map(BlockWeekStrip.session(for:)), calendar: calendar)
    }
}

/// The mark of each session on a block's page (issue #1034), the week strip's marks on Today and
/// in Plan: done, planned, today, missed or skipped. Missed follows the place the block is in:
/// while it runs, a planned session before today is missed, as on Today; once it has ended
/// (closed, or left open when a later block started), only one before its last trained or
/// skipped day, as in its ring (`BlockOutcome.counts`). A ride started from the Ride tab that
/// never got going is never missed.
nonisolated public enum BlockDayMark: Equatable, Sendable {
    case done
    case planned
    case today
    case missed
    case skipped

    /// The marks of `sessions` by id. `hasEnded` is false for the running block (and for one
    /// that hasn't begun), true for a closed or superseded one.
    public static func marks(
        sessions: [BlockWeekStrip.Session], hasEnded: Bool, today: Date, calendar: Calendar = .current
    ) -> [UUID: BlockDayMark] {
        let startOfToday = calendar.startOfDay(for: today)
        let missedBefore: Date? = if hasEnded {
            sessions
                .filter { !$0.isAbandonedRide && $0.status != .planned }
                .map { calendar.startOfDay(for: $0.date) }
                .max()
        } else {
            startOfToday
        }
        var result: [UUID: BlockDayMark] = [:]
        for session in sessions {
            result[session.id] = mark(
                for: session, missedBefore: missedBefore, startOfToday: startOfToday, calendar: calendar
            )
        }
        return result
    }

    private static func mark(
        for session: BlockWeekStrip.Session, missedBefore: Date?, startOfToday: Date, calendar: Calendar
    ) -> BlockDayMark {
        switch session.status {
        case .completed: return .done
        case .skipped: return .skipped
        case .planned:
            let day = calendar.startOfDay(for: session.date)
            if !session.isAbandonedRide, let missedBefore, day < missedBefore { return .missed }
            return day == startOfToday ? .today : .planned
        }
    }
}

extension BlockDayMark {
    /// The marks of `block`'s days by id.
    @MainActor
    public static func marks(
        block: TrainingBlock, hasEnded: Bool, today: Date = Date(), calendar: Calendar = .current
    ) -> [UUID: BlockDayMark] {
        marks(
            sessions: block.allDays.map(BlockWeekStrip.session(for:)),
            hasEnded: hasEnded, today: today, calendar: calendar
        )
    }
}
