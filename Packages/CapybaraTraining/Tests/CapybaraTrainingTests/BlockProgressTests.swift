import Testing
import Foundation
@testable import CapybaraTraining

@Suite("BlockProgress")
struct BlockProgressTests {

    /// Uses a fixed Gregorian calendar so weekday math is deterministic regardless of the
    /// machine's locale/time zone.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// 2026-06-01 is a Monday.
    private func date(_ day: Int, hour: Int = 8) -> Date {
        var components = DateComponents()
        components.year = 2026; components.month = 6; components.day = day; components.hour = hour
        guard let date = calendar.date(from: components) else {
            Issue.record("invalid fixture date 2026-06-\(day)")
            return Date()
        }
        return date
    }

    private func candidate(
        _ day: Int, _ status: TrainingDayStatus, id: UUID = UUID()
    ) -> BlockProgress.DayCandidate {
        BlockProgress.DayCandidate(id: id, date: date(day), status: status)
    }

    // MARK: - Week columns

    @Test("Week columns bucket days by Monday-anchored week, ordered by session index")
    func sr_08589861_ak_x1dv_weekColumnsPlacement() {
        // Week 1: Mon 1st, Wed 3rd, Fri 5th. Week 2: Mon 8th, Wed 10th.
        let days = [
            candidate(1, .completed), candidate(3, .completed), candidate(5, .planned),
            candidate(8, .planned), candidate(10, .planned)
        ]
        let layout = BlockProgress.weekColumns(days: days, currentDayID: nil, calendar: calendar)

        #expect(layout.weeks.count == 2)
        #expect(layout.rowCount == 3)
        // Column 1: three sessions, ordered by date, labeled Mon/Wed/Fri (0/2/4).
        #expect(layout.weeks[0].slots.map(\.weekday) == [0, 2, 4])
        #expect(layout.weeks[0].slots.map(\.state) == [.completed, .completed, .pending])
        // Column 2 has two sessions and is padded to rowCount with an empty slot.
        #expect(layout.weeks[1].slots.map(\.weekday) == [0, 2, nil])
        #expect(layout.weeks[1].slots[2].state == .empty)
        #expect(layout.weeks[1].slots[2].dayID == nil)
    }

    @Test("A moved session keeps its slot and only relabels its weekday")
    func sr_08589861_ak_hhp5_weekColumnsMovedDay() {
        // Same block, but the middle session of week 1 moved from Wed (3rd) to Tue (2nd).
        let moved = [candidate(1, .completed), candidate(2, .completed), candidate(5, .planned)]
        let layout = BlockProgress.weekColumns(days: moved, currentDayID: nil, calendar: calendar)
        // Still three ordered slots; slot 2 now reads Tue (1) instead of Wed (2), position unchanged.
        #expect(layout.weeks[0].slots.map(\.weekday) == [0, 1, 4])
    }

    @Test("Slots carry the day id for tap routing and mark the current week")
    func sr_08589861_ak_x1dv_weekColumnsCurrentWeek() {
        let currentID = UUID()
        let days = [
            candidate(1, .completed), candidate(3, .planned, id: currentID),
            candidate(8, .planned)
        ]
        let layout = BlockProgress.weekColumns(
            days: days, currentDayID: currentID, calendar: calendar
        )
        #expect(layout.weeks[0].slots[1].state == .current)
        #expect(layout.weeks[0].slots[1].dayID == currentID)
        #expect(layout.weeks[0].containsCurrent)
        #expect(!layout.weeks[1].containsCurrent)
    }

    @Test("An empty block yields no week columns")
    func sr_08589861_ak_fvtm_weekColumnsEmpty() {
        let layout = BlockProgress.weekColumns(days: [], currentDayID: nil, calendar: calendar)
        #expect(layout.weeks.isEmpty)
        #expect(layout.rowCount == 0)
    }

    @Test("Two sessions on the same day keep both slots, ordered by input")
    func sr_08589861_ak_hhp5_weekColumnsSameDayCollision() {
        // Two Monday sessions (e.g. AM/PM) do not merge — they stack as two ordered slots.
        let days = [candidate(1, .completed), candidate(1, .planned)]
        let layout = BlockProgress.weekColumns(days: days, currentDayID: nil, calendar: calendar)
        #expect(layout.weeks.count == 1)
        #expect(layout.rowCount == 2)
        #expect(layout.weeks[0].slots.map(\.state) == [.completed, .pending])
    }

    @Test("completedCount counts only completed days")
    func sr_08589861_ak_fvtm_completedCount() {
        let days = [
            candidate(1, .completed), candidate(3, .completed),
            candidate(5, .skipped), candidate(8, .planned)
        ]
        #expect(BlockProgress.completedCount(days: days) == 2)
        #expect(BlockProgress.completedCount(days: days + [candidate(9, .planned)]) == 2)
        #expect(BlockProgress.completedCount(days: [candidate(1, .skipped)]) == 0)
    }

    @Test("isCompleted is true once no day is still planned")
    func sr_08589861_ak_fvtm_isCompleted() {
        #expect(BlockProgress.isCompleted(days: [
            candidate(1, .completed), candidate(3, .skipped), candidate(5, .completed)
        ]))
        #expect(!BlockProgress.isCompleted(days: [
            candidate(1, .completed), candidate(3, .planned)
        ]))
        #expect(!BlockProgress.isCompleted(days: []))
    }

    // MARK: - Weekday symbols

    @Test("Very-short weekday symbols reorder to Monday-first, matching the grid's weekday index")
    func sr_08589861_ak_x1dv_mondayFirstVeryShortWeekdaySymbols() {
        var enCalendar = Calendar(identifier: .gregorian)
        enCalendar.locale = Locale(identifier: "en_US")

        let symbols = BlockProgress.mondayFirstVeryShortWeekdaySymbols(calendar: enCalendar)

        #expect(symbols.count == 7)
        // Calendar symbols are Sunday-first; index 0 (Monday) is the calendar's Monday (index 1),
        // index 6 (Sunday) is the calendar's Sunday (index 0).
        #expect(symbols[0] == enCalendar.veryShortWeekdaySymbols[1])
        #expect(symbols[6] == enCalendar.veryShortWeekdaySymbols[0])
        #expect(symbols == (0..<7).map { enCalendar.veryShortWeekdaySymbols[($0 + 1) % 7] })
    }

    @Test("Full weekday symbols reorder to Monday-first the same way as the very-short symbols")
    func sr_08589861_ak_x1dv_mondayFirstWeekdaySymbols() {
        var enCalendar = Calendar(identifier: .gregorian)
        enCalendar.locale = Locale(identifier: "en_US")

        let symbols = BlockProgress.mondayFirstWeekdaySymbols(calendar: enCalendar)

        #expect(symbols.count == 7)
        #expect(symbols[0] == enCalendar.weekdaySymbols[1])
        #expect(symbols[6] == enCalendar.weekdaySymbols[0])
        #expect(symbols == (0..<7).map { enCalendar.weekdaySymbols[($0 + 1) % 7] })
    }
}
