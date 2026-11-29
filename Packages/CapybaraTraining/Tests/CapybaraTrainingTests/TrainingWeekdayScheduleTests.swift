import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

// MARK: - TrainingWeekdaySchedule

@Suite("TrainingWeekdaySchedule")
struct TrainingWeekdayScheduleTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    @Test("Dates start at the first selected weekday on or after the start date")
    func sr_10fd75f4_ak_g2gt_datesUseSelectedWeekdaysFromStartDate() throws {
        let dates = TrainingWeekdaySchedule.dates(
            count: 4,
            startingAt: try date(2026, 6, 27),
            weekdays: [2, 4, 6],
            calendar: calendar
        )

        #expect(dates == [
            try date(2026, 6, 29),
            try date(2026, 7, 1),
            try date(2026, 7, 3),
            try date(2026, 7, 6)
        ])
    }

    @Test("Encoding normalizes duplicates and invalid weekdays")
    func sr_10fd75f4_ak_k6n6_encodingNormalizesWeekdays() {
        #expect(TrainingWeekdaySchedule.encode([6, 2, 2, 9, 4, 0]) == "2,4,6")
        #expect(TrainingWeekdaySchedule.decode("6,2,2,9,4,0") == [2, 4, 6])
    }

    @Test("Wed, Sun, and the Mon in the same week all snap to that week's Monday")
    func sr_10fd75f4_ak_qk5d_mondayOfWeekSnapsWithinSameWeek() throws {
        let monday = try date(2026, 6, 1)
        let wednesday = try date(2026, 6, 3)
        let sunday = try date(2026, 6, 7)

        #expect(TrainingWeekdaySchedule.mondayOfWeek(for: monday, calendar: calendar) == monday)
        #expect(TrainingWeekdaySchedule.mondayOfWeek(for: wednesday, calendar: calendar) == monday)
        #expect(TrainingWeekdaySchedule.mondayOfWeek(for: sunday, calendar: calendar) == monday)
    }
}

// MARK: - TrainingBlock.allDays

@Suite("TrainingBlock.allDays")
@MainActor
struct TrainingBlockAllDaysTests {

    @Test("Days across several cycles are all present, in cycle-then-day order")
    func sr_10fd75f4_ak_vq57_allDaysSpansCyclesInOrder() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let block = TrainingBlock()
        context.insert(block)

        let cycle2 = TrainingCycle(); cycle2.sortOrder = 1; cycle2.block = block
        block.cycles.append(cycle2); context.insert(cycle2)
        let cycle1 = TrainingCycle(); cycle1.sortOrder = 0; cycle1.block = block
        block.cycles.append(cycle1); context.insert(cycle1)

        let day1b = TrainingDay(); day1b.sortOrder = 1; day1b.cycle = cycle1
        cycle1.days.append(day1b); context.insert(day1b)
        let day1a = TrainingDay(); day1a.sortOrder = 0; day1a.cycle = cycle1
        cycle1.days.append(day1a); context.insert(day1a)
        let day2a = TrainingDay(); day2a.sortOrder = 0; day2a.cycle = cycle2
        cycle2.days.append(day2a); context.insert(day2a)

        #expect(block.allDays == [day1a, day1b, day2a])
    }

    @Test("An empty block's allDays is empty")
    func sr_10fd75f4_ak_vq57_allDaysEmptyForEmptyBlock() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let block = TrainingBlock()
        context.insert(block)

        #expect(block.allDays == [])
    }
}
