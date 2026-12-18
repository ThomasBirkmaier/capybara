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

    // MARK: - Completed count

    @Test("completedCount counts only completed days")
    func sr_08589861_ak_kr92_completedCount() {
        let days = [
            candidate(1, .completed), candidate(3, .completed),
            candidate(5, .skipped), candidate(8, .planned)
        ]
        #expect(BlockProgress.completedCount(days: days) == 2)
        #expect(BlockProgress.completedCount(days: days + [candidate(9, .planned)]) == 2)
        #expect(BlockProgress.completedCount(days: [candidate(1, .skipped)]) == 0)
    }

    @Test("isCompleted is true once no day is still planned")
    func sr_08589861_ak_kr92_isCompleted() {
        #expect(BlockProgress.isCompleted(days: [
            candidate(1, .completed), candidate(3, .skipped), candidate(5, .completed)
        ]))
        #expect(!BlockProgress.isCompleted(days: [
            candidate(1, .completed), candidate(3, .planned)
        ]))
        #expect(!BlockProgress.isCompleted(days: []))
    }

    // MARK: - Weekday symbols

    @Test("Very-short weekday symbols reorder to Monday-first, matching the week plan's Monday-first order")
    func sr_74e64d6e_ak_c6h7_mondayFirstVeryShortWeekdaySymbols() {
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
    func sr_74e64d6e_ak_c6h7_mondayFirstWeekdaySymbols() {
        var enCalendar = Calendar(identifier: .gregorian)
        enCalendar.locale = Locale(identifier: "en_US")

        let symbols = BlockProgress.mondayFirstWeekdaySymbols(calendar: enCalendar)

        #expect(symbols.count == 7)
        #expect(symbols[0] == enCalendar.weekdaySymbols[1])
        #expect(symbols[6] == enCalendar.weekdaySymbols[0])
        #expect(symbols == (0..<7).map { enCalendar.weekdaySymbols[($0 + 1) % 7] })
    }
}
