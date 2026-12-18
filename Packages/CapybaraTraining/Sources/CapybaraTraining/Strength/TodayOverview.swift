import Foundation

/// What the Today tab shows for the running block (issue #512): the sessions planned for today,
/// the earlier sessions still open (missed), the next session after today, and the current
/// Monday-anchored week as a row of days. Pure (`nonisolated enum`) over lightweight candidates
/// so it is directly unit-testable; the app maps `TrainingDay`s in.
///
/// Nothing here gates anything: a missed day is only a hint, and every planned day can be
/// opened. Strength and ride days are treated alike, except that `canMoveToToday` only checks
/// against days of the same kind (the two kinds may share a date, see `TrainingDayDateBounds`).
nonisolated public enum TodayOverview {

    public struct Candidate: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var status: TrainingDayStatus
        public var isCycling: Bool

        public init(id: UUID, date: Date, status: TrainingDayStatus, isCycling: Bool) {
            self.id = id
            self.date = date
            self.status = status
            self.isCycling = isCycling
        }
    }

    /// How one session reads in the week row.
    public enum SessionState: Equatable, Sendable {
        /// Planned for a later day.
        case upcoming
        /// Planned for today.
        case today
        /// Planned for an earlier day and still open.
        case missed
        case completed
        case skipped
    }

    public struct Session: Equatable, Sendable {
        public var id: UUID
        public var isCycling: Bool
        public var state: SessionState

        public init(id: UUID, isCycling: Bool, state: SessionState) {
            self.id = id
            self.isCycling = isCycling
            self.state = state
        }
    }

    /// One day of the week row. `weekday` is 0 = Monday … 6 = Sunday.
    public struct WeekDay: Equatable, Sendable {
        public var weekday: Int
        public var date: Date
        public var isToday: Bool
        public var sessions: [Session]

        public init(weekday: Int, date: Date, isToday: Bool, sessions: [Session]) {
            self.weekday = weekday
            self.date = date
            self.isToday = isToday
            self.sessions = sessions
        }
    }

    public struct Overview: Equatable, Sendable {
        /// Planned sessions dated today, in date order.
        public var today: [UUID]
        /// Sessions dated today that are already completed, in date order.
        public var completedToday: [UUID]
        /// Planned sessions dated before today, oldest first.
        public var missed: [UUID]
        /// The earliest planned session after today; nil when none is left.
        public var next: UUID?
        /// The seven days of today's Monday-anchored week.
        public var week: [WeekDay]

        public init(today: [UUID], completedToday: [UUID], missed: [UUID], next: UUID?, week: [WeekDay]) {
            self.today = today
            self.completedToday = completedToday
            self.missed = missed
            self.next = next
            self.week = week
        }
    }

    public static func overview(
        days: [Candidate], today: Date = Date(), calendar: Calendar = .current
    ) -> Overview {
        let todayStart = calendar.startOfDay(for: today)
        // Stable date order: ties keep the input order (the block's own day order).
        let ordered = days.enumerated().sorted { lhs, rhs in
            lhs.element.date != rhs.element.date ? lhs.element.date < rhs.element.date : lhs.offset < rhs.offset
        }.map(\.element)

        var todayIDs: [UUID] = []
        var completedToday: [UUID] = []
        var missed: [UUID] = []
        var next: UUID?
        for day in ordered {
            let dayStart = calendar.startOfDay(for: day.date)
            switch day.status {
            case .planned:
                if dayStart < todayStart {
                    missed.append(day.id)
                } else if dayStart == todayStart {
                    todayIDs.append(day.id)
                } else if next == nil {
                    next = day.id
                }
            case .completed:
                if dayStart == todayStart { completedToday.append(day.id) }
            case .skipped:
                break
            }
        }

        return Overview(
            today: todayIDs, completedToday: completedToday, missed: missed, next: next,
            week: week(of: ordered, today: todayStart, calendar: calendar)
        )
    }

    /// Whether a missed day may move to today: only when no other non-skipped day of the same
    /// kind lies after its date up to and including today — the session's date picker
    /// (`TrainingDayDateBounds`) never moves a day onto or past a neighbour either, and a date
    /// holds at most one ride. Also false for a day that isn't planned or isn't in the past.
    public static func canMoveToToday(
        _ dayID: UUID, in days: [Candidate], today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        guard let day = days.first(where: { $0.id == dayID }), day.status == .planned else { return false }
        let todayStart = calendar.startOfDay(for: today)
        let dayStart = calendar.startOfDay(for: day.date)
        guard dayStart < todayStart else { return false }
        return !days.contains { other in
            guard other.id != dayID, other.isCycling == day.isCycling, other.status != .skipped else { return false }
            let otherStart = calendar.startOfDay(for: other.date)
            return otherStart > dayStart && otherStart <= todayStart
        }
    }

    /// `date` moved onto today's calendar day, keeping its time of day.
    public static func movedToToday(_ date: Date, today: Date = Date(), calendar: Calendar = .current) -> Date {
        let time = calendar.dateComponents([.hour, .minute, .second], from: date)
        let todayStart = calendar.startOfDay(for: today)
        return calendar.date(
            bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: todayStart
        ) ?? todayStart
    }

    /// A ride's headline target for the Today card: the power range of its hardest segment
    /// (highest upper bound; the earlier one on a tie). nil when no segment plans power.
    public static func peakPower(of segments: [RideSegment]) -> TargetCorridor.Range? {
        segments.compactMap(\.power).reduce(nil as TargetCorridor.Range?) { best, power in
            guard let best else { return power }
            return power.upper > best.upper ? power : best
        }
    }

    // MARK: - Internals

    private static func week(of ordered: [Candidate], today todayStart: Date, calendar: Calendar) -> [WeekDay] {
        let mondayCalendar = calendar.mondayFirst
        let weekStart = mondayCalendar.dateInterval(of: .weekOfYear, for: todayStart)?.start ?? todayStart
        return (0..<7).map { offset in
            let date = mondayCalendar.date(byAdding: .day, value: offset, to: weekStart) ?? weekStart
            let dateStart = mondayCalendar.startOfDay(for: date)
            let sessions = ordered
                .filter { mondayCalendar.startOfDay(for: $0.date) == dateStart }
                .map { day in
                    Session(
                        id: day.id, isCycling: day.isCycling,
                        state: state(of: day, dayStart: dateStart, todayStart: todayStart)
                    )
                }
            return WeekDay(weekday: offset, date: dateStart, isToday: dateStart == todayStart, sessions: sessions)
        }
    }

    private static func state(of day: Candidate, dayStart: Date, todayStart: Date) -> SessionState {
        switch day.status {
        case .completed: return .completed
        case .skipped: return .skipped
        case .planned:
            if dayStart < todayStart { return .missed }
            return dayStart == todayStart ? .today : .upcoming
        }
    }
}

@MainActor
extension TodayOverview {
    /// Moves a missed `day` onto today's calendar day, keeping its time of day. Its planned start
    /// time (issue #942) is dropped: it named an hour of the missed day, and today it would show a
    /// time that may already have passed. The caller saves.
    public static func moveToToday(_ day: TrainingDay, today: Date = Date(), calendar: Calendar = .current) {
        day.date = movedToToday(day.date, today: today, calendar: calendar)
        day.plannedStartMinute = nil
    }
}
