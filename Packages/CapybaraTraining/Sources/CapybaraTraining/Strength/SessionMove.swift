import Foundation

/// Moving a planned session to another day from its plan screen (issue #788): the date of a
/// strength or ride session opens a calendar, and the session moves to the day picked there.
///
/// - A strength session stays between the strength sessions before and after it
///   (`TrainingDayDateBounds`), so day 2 never comes before day 1. Rides don't fence it.
/// - A ride has no order: any day from the floor on.
/// - The floor is the earliest of the block's start, today and the session's own day: a session
///   can come forward to today even before the block's planned start, never further back.
/// - Moving a session of a scheduled block onto today (or earlier) starts the block, since a
///   block runs from its earliest day. The block running until then stays open and moves to
///   Earlier blocks (#788). The move is refused while any workout or ride holds the session slot.
/// - Only a session with nothing started or logged moves from the plan.
nonisolated public enum SessionMove {

    /// The earliest day a session may move to: the earliest of the block's start, today and the
    /// session's own day.
    public static func floor(blockStart: Date, current: Date, today: Date, calendar: Calendar = .current) -> Date {
        min(calendar.startOfDay(for: blockStart), calendar.startOfDay(for: today), calendar.startOfDay(for: current))
    }

    /// The range a session may move within. `strengthNeighbours` are the dates and statuses of the
    /// block's OTHER strength sessions; nil for a ride, which no session fences.
    public static func range(
        current: Date, strengthNeighbours: [(date: Date, status: TrainingDayStatus)]?,
        blockStart: Date, today: Date, calendar: Calendar = .current
    ) -> (lower: Date, upper: Date?) {
        let lowest = floor(blockStart: blockStart, current: current, today: today, calendar: calendar)
        guard let strengthNeighbours else { return (lowest, nil) }
        let bounds = TrainingDayDateBounds.bounds(
            for: current, others: strengthNeighbours, blockStart: lowest, calendar: calendar
        )
        return (bounds.lower ?? lowest, bounds.upper)
    }

    /// Whether `target` lies inside `range`, compared by calendar day.
    public static func contains(
        _ range: (lower: Date, upper: Date?), _ target: Date, calendar: Calendar = .current
    ) -> Bool {
        let day = calendar.startOfDay(for: target)
        guard day >= calendar.startOfDay(for: range.lower) else { return false }
        return range.upper.map { day <= calendar.startOfDay(for: $0) } ?? true
    }
}

@MainActor
extension TrainingDay {
    /// Whether the plan screen may move this session (issue #788): planned, never started, nothing
    /// logged, in an open block. Issue #919: the empty rows a look into the session lays out don't
    /// count as logged.
    public var canMoveInPlan: Bool {
        guard status == .planned, startedAt == nil, let block = cycle?.block,
              BlockLifecycle.isOpen(block.lifecycleCandidate) else { return false }
        return !exercises.contains { $0.loggedSets.contains(where: \.holdsRecordedValue) }
    }

    /// The range the plan screen offers for this session (`SessionMove.range`).
    public func moveRange(today: Date = Date(), calendar: Calendar = .current) -> (lower: Date, upper: Date?) {
        let block = cycle?.block
        let neighbours: [(date: Date, status: TrainingDayStatus)]? = isCycling ? nil : (block?.allDays ?? [])
            .filter { $0.id != id && !$0.isCycling }
            .map { (date: $0.date, status: $0.status) }
        return SessionMove.range(
            current: date, strengthNeighbours: neighbours, blockStart: block?.startDate ?? date,
            today: today, calendar: calendar
        )
    }

    /// Whether the plan screen offers "Start" for this session (issue #788): a planned session on
    /// today whose block runs, as after a move onto today.
    public func startsFromPlan(today: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard status == .planned, calendar.isDate(date, inSameDayAs: today),
              let block = cycle?.block else { return false }
        return BlockLifecycle.isActive(block.lifecycleCandidate, today: today, calendar: calendar)
    }

    /// Whether moving this session to `target` starts its block: the block is scheduled and
    /// `target` is today or earlier.
    public func moveStartsBlock(to target: Date, today: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let block = cycle?.block,
              BlockLifecycle.isScheduled(block.lifecycleCandidate, today: today, calendar: calendar) else {
            return false
        }
        return calendar.startOfDay(for: target) <= calendar.startOfDay(for: today)
    }

    /// Moves this session to `target`'s day, keeping its time of day (issue #788). When that starts
    /// its block, the move is refused while any session slot is held (`sessionDayIDs`); the block
    /// running until now stays open (#788). False when the rule refuses; nothing then changes.
    /// The caller saves.
    @discardableResult
    public func moveInPlan(
        to target: Date, sessionDayIDs: [UUID?], today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        guard canMoveInPlan, !calendar.isDate(target, inSameDayAs: date),
              SessionMove.contains(moveRange(today: today, calendar: calendar), target, calendar: calendar)
        else { return false }
        if moveStartsBlock(to: target, today: today, calendar: calendar) {
            guard !sessionDayIDs.contains(where: { $0 != nil }) else { return false }
        }
        WeekPlan.move(self, to: target, calendar: calendar)
        return true
    }
}
