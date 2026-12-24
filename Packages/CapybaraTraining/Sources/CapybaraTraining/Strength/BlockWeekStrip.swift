import Foundation

/// The running block as a strip of its weeks (issue #949), for the Progress tab's "Running block"
/// card: one column per week of the block (its `TrainingCycle`s in block order, never calendar
/// weeks, since a block may start on any weekday), one mark per strength session and per ride,
/// done, skipped or open, the current week marked, and the sessions done out of all.
///
/// Pure (`nonisolated enum`) over lightweight inputs so it is directly unit-testable; the
/// `@MainActor` wrapper `strip(block:today:calendar:)` maps the models in.
nonisolated public enum BlockWeekStrip {

    public enum Kind: Equatable, Sendable {
        case strength
        case ride
    }

    public enum Mark: Equatable, Sendable {
        case done
        case skipped
        case open
    }

    /// One session of a week, as the strip reads it.
    public struct Session: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var kind: Kind
        public var status: TrainingDayStatus
        /// A ride started from the Ride tab that never got going (`RideTabStart.isAbandoned`
        /// without the stopwatch check): it gets no mark and counts nowhere.
        public var isAbandonedRide: Bool

        public init(
            id: UUID = UUID(), date: Date, kind: Kind, status: TrainingDayStatus, isAbandonedRide: Bool = false
        ) {
            self.id = id
            self.date = date
            self.kind = kind
            self.status = status
            self.isAbandonedRide = isAbandonedRide
        }
    }

    /// One week of the block, as the strip reads it.
    public struct WeekInput: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var isDeload: Bool
        public var sessions: [Session]

        public init(id: UUID = UUID(), name: String, isDeload: Bool = false, sessions: [Session]) {
            self.id = id
            self.name = name
            self.isDeload = isDeload
            self.sessions = sessions
        }
    }

    /// One mark in a week column.
    public struct Entry: Equatable, Sendable {
        public var id: UUID
        public var kind: Kind
        public var mark: Mark
        /// The session's day, for counting sessions per seven days (`BlockReview`, issue #1101).
        public var date: Date
    }

    /// One week column.
    public struct Week: Equatable, Identifiable, Sendable {
        public var id: UUID
        /// Raw cycle name, possibly empty; display sites fall back to "Week n".
        public var name: String
        public var isDeload: Bool
        public var isCurrent: Bool
        /// The week's sessions in date order, a strength session before a ride on the same date.
        public var entries: [Entry]
    }

    public struct Strip: Equatable, Sendable {
        public var weeks: [Week]
        /// Index of the current week in `weeks`; nil without weeks.
        public var currentIndex: Int?
        /// How many weeks the block is planned to have, counting repeats not created yet.
        public var plannedWeekCount: Int
        /// Sessions trained.
        public var done: Int
        /// All sessions with a mark: trained, skipped and open.
        public var total: Int
        /// Whether any week holds a ride, so a strip without rides draws no ride legend.
        public var hasRides: Bool
        /// True once no session is still open (an empty block never is).
        public var isCompleted: Bool

        /// 1-based number of the current week, shown against `plannedWeekCount`.
        public var currentWeekNumber: Int? {
            currentIndex.map { $0 + 1 }
        }
    }

    /// Lays the block's weeks out as the strip. The current week is the one a free ride saved
    /// `today` goes into (`RideTabStart.cycleIndex`): the week whose days span today, else the
    /// last one that started before today, else the first. `pendingWeeks` are the weeks the block
    /// plans but hasn't created yet (`BlockPlanner.pendingIterationCount`); they count in
    /// `plannedWeekCount` only.
    public static func strip(
        weeks input: [WeekInput], pendingWeeks: Int = 0, today: Date, calendar: Calendar = .current
    ) -> Strip {
        let currentIndex = RideTabStart.cycleIndex(
            cycleDays: input.map { $0.sessions.map(\.date) }, on: today, calendar: calendar
        )
        var weeks: [Week] = []
        var counted: [BlockProgress.DayCandidate] = []
        var hasRides = false
        for (index, week) in input.enumerated() {
            let sessions = week.sessions
                .enumerated()
                .filter { !$0.element.isAbandonedRide }
                .sorted { lhs, rhs in
                    let left = calendar.startOfDay(for: lhs.element.date)
                    let right = calendar.startOfDay(for: rhs.element.date)
                    if left != right { return left < right }
                    if lhs.element.kind != rhs.element.kind { return lhs.element.kind == .strength }
                    if lhs.element.date != rhs.element.date { return lhs.element.date < rhs.element.date }
                    return lhs.offset < rhs.offset
                }
                .map(\.element)
            hasRides = hasRides || sessions.contains { $0.kind == .ride }
            counted += sessions.map { BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status) }
            weeks.append(Week(
                id: week.id, name: week.name, isDeload: week.isDeload,
                isCurrent: index == currentIndex,
                entries: sessions.map { Entry(id: $0.id, kind: $0.kind, mark: mark(for: $0.status), date: $0.date) }
            ))
        }
        return Strip(
            weeks: weeks,
            currentIndex: currentIndex,
            plannedWeekCount: input.count + max(0, pendingWeeks),
            done: BlockProgress.completedCount(days: counted),
            total: counted.count,
            hasRides: hasRides,
            isCompleted: BlockProgress.isCompleted(days: counted)
        )
    }

    private static func mark(for status: TrainingDayStatus) -> Mark {
        switch status {
        case .completed: .done
        case .skipped: .skipped
        case .planned: .open
        }
    }
}

extension BlockWeekStrip {
    /// The strip of `block`, its weeks in block order. A day without a week can't occur (every
    /// day belongs to a cycle) and is left out.
    @MainActor
    public static func strip(
        block: TrainingBlock, today: Date = Date(), calendar: Calendar = .current
    ) -> Strip {
        let weeks = block.sortedCycles.map { cycle in
            WeekInput(
                id: cycle.id, name: cycle.name, isDeload: cycle.isDeloadWeek,
                sessions: cycle.days.map(session(for:))
            )
        }
        return strip(
            weeks: weeks, pendingWeeks: BlockPlanner.pendingIterationCount(in: block),
            today: today, calendar: calendar
        )
    }

    /// A day of a block as the strip reads it; `BlockOutcome` counts the same sessions.
    @MainActor
    public static func session(for day: TrainingDay) -> Session {
        Session(
            id: day.id, date: day.date, kind: day.isCycling ? .ride : .strength,
            status: day.status,
            isAbandonedRide: day.isCycling && day.rideOrigin != nil && day.status == .planned
                && day.startedAt == nil && day.rideResult == nil
        )
    }
}
