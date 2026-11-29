import Foundation

/// Computes the "Current block progress" widget data: a training block's days laid out as
/// Monday-anchored week columns plus the completed-count/finished KPIs. Pure
/// (`nonisolated enum`) over lightweight candidates so it is directly unit-testable; a
/// `@MainActor` wrapper maps `TrainingDay`s in (pattern: `CurrentDayResolver`).
nonisolated public enum BlockProgress {

    public struct DayCandidate: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var status: TrainingDayStatus

        public init(id: UUID, date: Date, status: TrainingDayStatus) {
            self.id = id
            self.date = date
            self.status = status
        }
    }

    public enum CellState: Equatable, Sendable {
        /// No training day scheduled on this slot.
        case empty
        /// The resolved current day (highlight ring).
        case current
        case completed
        case pending
        case skipped
    }

    // MARK: - Week columns (widget layout)

    /// One session slot inside a week column: the rendered state, the day's id (nil on a padding
    /// slot), and the day's actual weekday for its label. `weekday` is 0 = Monday … 6 = Sunday;
    /// nil on a padding slot. Because slots are ordered by session index (not weekday), moving a
    /// day keeps its slot and only its `weekday` label changes.
    public struct DaySlot: Equatable, Sendable {
        public var state: CellState
        public var dayID: UUID?
        public var weekday: Int?

        public init(state: CellState, dayID: UUID? = nil, weekday: Int? = nil) {
            self.state = state
            self.dayID = dayID
            self.weekday = weekday
        }
    }

    /// One Monday-anchored week as a vertical stack of session slots, first session on top.
    /// Padded to the widest week's session count so columns line up. `containsCurrent` drives
    /// the highlighted-week ring.
    public struct WeekColumn: Equatable, Sendable {
        public var slots: [DaySlot]
        public var containsCurrent: Bool

        public init(slots: [DaySlot], containsCurrent: Bool) {
            self.slots = slots
            self.containsCurrent = containsCurrent
        }
    }

    /// The block laid out as consecutive week columns. `rowCount` is the widest week's session
    /// count (every column is padded to it); 0 for an empty block.
    public struct WeekLayout: Equatable, Sendable {
        public var weeks: [WeekColumn]
        public var rowCount: Int

        public init(weeks: [WeekColumn], rowCount: Int) {
            self.weeks = weeks
            self.rowCount = rowCount
        }
    }

    /// Lays the block's days out as consecutive Monday-anchored week columns. Within a week the
    /// days are ordered by date (ties keep input order) and stacked by session index — so a
    /// moved day keeps its slot and only its weekday label changes. Columns are padded to the
    /// widest week's session count so they align. Empty blocks yield no columns.
    public static func weekColumns(
        days: [DayCandidate], currentDayID: UUID?, calendar: Calendar = .current
    ) -> WeekLayout {
        guard !days.isEmpty else { return WeekLayout(weeks: [], rowCount: 0) }
        var mondayCalendar = calendar
        mondayCalendar.firstWeekday = 2

        let weekStarts = days.map { weekStart(of: $0.date, calendar: mondayCalendar) }
        guard let firstWeek = weekStarts.min(), let lastWeek = weekStarts.max() else {
            return WeekLayout(weeks: [], rowCount: 0)
        }
        let weekCount = (mondayCalendar.dateComponents(
            [.weekOfYear], from: firstWeek, to: lastWeek
        ).weekOfYear ?? 0) + 1

        // Bucket days by week index, tagging each with its input order for a stable sort.
        var buckets = Array(repeating: [(order: Int, day: DayCandidate)](), count: weekCount)
        for (order, day) in days.enumerated() {
            let start = weekStart(of: day.date, calendar: mondayCalendar)
            let row = mondayCalendar.dateComponents(
                [.weekOfYear], from: firstWeek, to: start
            ).weekOfYear ?? 0
            guard buckets.indices.contains(row) else { continue }
            buckets[row].append((order, day))
        }

        var weeks: [WeekColumn] = []
        var rowCount = 0
        for bucket in buckets {
            let ordered = bucket.sorted {
                $0.day.date != $1.day.date ? $0.day.date < $1.day.date : $0.order < $1.order
            }
            let slots = ordered.map { _, day in
                DaySlot(
                    state: cellState(for: day, currentDayID: currentDayID),
                    dayID: day.id,
                    weekday: mondayColumn(of: day.date, calendar: mondayCalendar)
                )
            }
            rowCount = max(rowCount, slots.count)
            weeks.append(WeekColumn(
                slots: slots, containsCurrent: slots.contains { $0.state == .current }
            ))
        }

        // Pad every column to the widest week so the widget's rows align across columns.
        let padded = weeks.map { column -> WeekColumn in
            var slots = column.slots
            slots.append(contentsOf:
                repeatElement(DaySlot(state: .empty), count: rowCount - slots.count))
            return WeekColumn(slots: slots, containsCurrent: column.containsCurrent)
        }
        return WeekLayout(weeks: padded, rowCount: rowCount)
    }

    /// "Trainings this block": completed days.
    public static func completedCount(days: [DayCandidate]) -> Int {
        days.count { $0.status == .completed }
    }

    /// A block is finished when no day is still open: every day was completed or skipped.
    /// Empty blocks (no days yet) are never "completed" — they are unstarted plans.
    public static func isCompleted(days: [DayCandidate]) -> Bool {
        !days.isEmpty && days.allSatisfy { $0.status != .planned }
    }

    // MARK: - Internals

    private static func cellState(for day: DayCandidate, currentDayID: UUID?) -> CellState {
        if day.id == currentDayID { return .current }
        switch day.status {
        case .completed: return .completed
        case .skipped: return .skipped
        case .planned: return .pending
        }
    }

    private static func weekStart(of date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start
            ?? calendar.startOfDay(for: date)
    }

    /// 0 = Monday … 6 = Sunday.
    private static func mondayColumn(of date: Date, calendar: Calendar) -> Int {
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday … 7 = Saturday
        return (weekday + 5) % 7
    }

    /// The calendar's very-short weekday symbols reordered to the grid's Monday-first
    /// convention (index 0 = Monday … 6 = Sunday), so a `DaySlot.weekday` indexes straight in.
    /// Calendar symbols are Sunday-first, so a fixed +1 offset maps Monday→index 1 … Sunday→index 0;
    /// the grid ordering stays locale-independent while the names stay locale-correct.
    public static func mondayFirstVeryShortWeekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortWeekdaySymbols   // Sunday-first
        guard symbols.count == 7 else { return symbols }
        return (0..<7).map { symbols[($0 + 1) % 7] }
    }

    /// The calendar's full weekday symbols (e.g. "Monday"), reordered the same way as
    /// `mondayFirstVeryShortWeekdaySymbols` — used for VoiceOver labels, where the full name
    /// reads better than the visual abbreviation.
    public static func mondayFirstWeekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.weekdaySymbols   // Sunday-first
        guard symbols.count == 7 else { return symbols }
        return (0..<7).map { symbols[($0 + 1) % 7] }
    }
}
