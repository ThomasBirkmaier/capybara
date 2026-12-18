import Foundation

/// A block's completed-count/finished figures over lightweight day candidates, and the
/// Monday-first weekday symbols the week rows label their days with. Pure (`nonisolated enum`)
/// so it is directly unit-testable. The running block's weeks are `BlockWeekStrip` (issue #949),
/// which replaced the Monday-anchored week columns kept here before.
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

    /// "Trainings this block": completed days.
    public static func completedCount(days: [DayCandidate]) -> Int {
        days.count { $0.status == .completed }
    }

    /// A block is finished when no day is still open: every day was completed or skipped.
    /// Empty blocks (no days yet) are never "completed" — they are unstarted plans.
    public static func isCompleted(days: [DayCandidate]) -> Bool {
        !days.isEmpty && days.allSatisfy { $0.status != .planned }
    }

    // MARK: - Weekday symbols

    /// The calendar's very-short weekday symbols reordered to the grid's Monday-first
    /// convention (index 0 = Monday … 6 = Sunday), so a Monday-first weekday index reads straight in.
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
