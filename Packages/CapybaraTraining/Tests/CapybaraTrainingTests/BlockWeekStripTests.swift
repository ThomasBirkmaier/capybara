import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The running block as weeks of sessions (issue #949): the strip on the Progress tab's
/// "Running block" card.
@Suite("BlockWeekStrip")
struct BlockWeekStripTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// A date in December 2026; the 6th, 13th and 20th are Sundays.
    private func date(_ day: Int, hour: Int = 8) -> Date {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = day; components.hour = hour
        guard let date = calendar.date(from: components) else {
            Issue.record("invalid fixture date 2026-12-\(day)")
            return Date()
        }
        return date
    }

    private func strength(
        _ day: Int, _ status: TrainingDayStatus = .planned, hour: Int = 8
    ) -> BlockWeekStrip.Session {
        BlockWeekStrip.Session(date: date(day, hour: hour), kind: .strength, status: status)
    }

    private func ride(
        _ day: Int, _ status: TrainingDayStatus = .planned, hour: Int = 17
    ) -> BlockWeekStrip.Session {
        BlockWeekStrip.Session(date: date(day, hour: hour), kind: .ride, status: status)
    }

    private func week(
        _ name: String, _ sessions: [BlockWeekStrip.Session], deload: Bool = false
    ) -> BlockWeekStrip.WeekInput {
        BlockWeekStrip.WeekInput(name: name, isDeload: deload, sessions: sessions)
    }

    @Test("A strength session and a ride on the same date are two marks in date order")
    func sr_08589861_ak_tstt_strengthAndRideOnOneDate() {
        // The ride is listed first and logged earlier in the day, yet on the same date the
        // strength session leads; the ride on the 3rd comes after both.
        let strip = BlockWeekStrip.strip(
            weeks: [week("W1", [
                ride(3), ride(1, .completed, hour: 7), strength(1, .completed, hour: 9)
            ])],
            today: date(1), calendar: calendar
        )
        #expect(strip.weeks[0].entries.map(\.kind) == [.strength, .ride, .ride])
        #expect(strip.weeks[0].entries.map(\.mark) == [.done, .done, .open])
        #expect(strip.total == 3)
    }

    @Test("Days stay in their week of the block even when it starts on a Sunday")
    func sr_08589861_ak_fwtj_blockWeeksNotCalendarWeeks() {
        // W1 runs Sunday 29 Nov to Friday 4 Dec, W2 from Sunday 6 Dec: calendar weeks from
        // Monday would put Sunday the 6th into W1's calendar week.
        let sundayBefore = date(1).addingTimeInterval(-2 * 86_400)
        let strip = BlockWeekStrip.strip(
            weeks: [
                week("W1", [
                    BlockWeekStrip.Session(
                        date: sundayBefore, kind: .strength, status: .completed
                    ),
                    strength(4, .completed)
                ]),
                week("W2", [strength(6), strength(11)])
            ],
            today: date(5), calendar: calendar
        )
        #expect(strip.weeks.map(\.name) == ["W1", "W2"])
        #expect(strip.weeks.map(\.entries.count) == [2, 2])
    }

    @Test("Marks show done, skipped or open; an abandoned Ride-tab ride shows none")
    func sr_08589861_ak_hcmp_marksAndAbandonedRide() {
        let abandoned = BlockWeekStrip.Session(
            date: date(2), kind: .ride, status: .planned, isAbandonedRide: true
        )
        let strip = BlockWeekStrip.strip(
            weeks: [week("W1", [strength(1, .completed), abandoned, strength(3, .skipped), ride(4)])],
            today: date(2), calendar: calendar
        )
        #expect(strip.weeks[0].entries.map(\.mark) == [.done, .skipped, .open])
        #expect(strip.weeks[0].entries.map(\.kind) == [.strength, .strength, .ride])
        #expect(strip.total == 3)
    }

    @Test("The current week is the week a free ride saved today goes into")
    func sr_08589861_ak_cdmm_currentWeekMatchesRidePlacement() {
        let weeks = [
            week("W1", [strength(1), strength(3)]),
            week("W2", [strength(8), strength(10)]),
            week("W3", [strength(15), strength(17)])
        ]
        let cycleDays = weeks.map { $0.sessions.map(\.date) }
        // Inside W2, in the gap between W2 and W3, before W1, after W3.
        let beforeStart = date(1).addingTimeInterval(-3 * 86_400)
        for today in [date(9), date(12), beforeStart, date(25)] {
            let strip = BlockWeekStrip.strip(weeks: weeks, today: today, calendar: calendar)
            let placed = RideTabStart.cycleIndex(cycleDays: cycleDays, on: today, calendar: calendar)
            #expect(strip.currentIndex == placed)
            #expect(strip.weeks.filter(\.isCurrent).count == 1)
        }
        #expect(BlockWeekStrip.strip(weeks: weeks, today: date(9), calendar: calendar).currentIndex == 1)
        #expect(BlockWeekStrip.strip(weeks: weeks, today: date(12), calendar: calendar).currentIndex == 1)
        #expect(BlockWeekStrip.strip(weeks: weeks, today: beforeStart, calendar: calendar).currentIndex == 0)
        #expect(BlockWeekStrip.strip(weeks: weeks, today: date(9), calendar: calendar).currentWeekNumber == 2)
    }

    @Test("A deload week is marked and an empty week stays as a column without marks")
    func sr_08589861_ak_vvw5_deloadAndEmptyWeek() {
        let strip = BlockWeekStrip.strip(
            weeks: [
                week("W1", [strength(1)]), week("W2", []), week("Deload", [strength(15)], deload: true)
            ],
            today: date(1), calendar: calendar
        )
        #expect(strip.weeks.count == 3)
        #expect(strip.weeks[1].entries.isEmpty)
        #expect(strip.weeks.map(\.isDeload) == [false, false, true])
    }

    @Test("Done counts trained sessions, the total all, and the block is done once nothing is open")
    func sr_08589861_ak_kr92_doneAndTotal() {
        let open = BlockWeekStrip.strip(
            weeks: [week("W1", [
                strength(1, .completed), ride(1, .completed), strength(3, .skipped), ride(4)
            ])],
            today: date(4), calendar: calendar
        )
        #expect(open.done == 2)
        #expect(open.total == 4)
        #expect(!open.isCompleted)
        #expect(open.hasRides)

        let finished = BlockWeekStrip.strip(
            weeks: [week("W1", [strength(1, .completed), strength(3, .skipped)])],
            today: date(4), calendar: calendar
        )
        #expect(finished.isCompleted)
        #expect(!finished.hasRides)
        #expect(!BlockWeekStrip.strip(weeks: [], today: date(1), calendar: calendar).isCompleted)
    }

    @Test("A week planned three times whose repeats aren't created counts three times")
    @MainActor
    func sr_08589861_ak_x840_pendingRepeatsCount() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = TrainingBlock()
        let template = TrainingCycle(); template.name = "W1"; template.iterations = 3
        let day = TrainingDay(); day.date = date(1)
        context.insert(block); context.insert(template); template.block = block
        context.insert(day); day.cycle = template
        let pending = BlockWeekStrip.strip(block: block, today: date(1), calendar: calendar)
        #expect(pending.weeks.count == 1)
        #expect(pending.plannedWeekCount == 3)

        // Once "Create weeks" made W2 and W3 from it, each copying iterations = 3, every week
        // counts once.
        for (order, name) in [(1, "W2"), (2, "W3")] {
            let created = TrainingCycle(); created.name = name; created.sortOrder = order
            created.iterations = 3; created.generatedFromCycleId = template.id
            context.insert(created); created.block = block
            let createdDay = TrainingDay(); createdDay.date = date(1 + 7 * order)
            context.insert(createdDay); createdDay.cycle = created
        }
        let rolledOut = BlockWeekStrip.strip(block: block, today: date(1), calendar: calendar)
        #expect(rolledOut.weeks.count == 3)
        #expect(rolledOut.plannedWeekCount == 3)
    }

    @Test("The model wrapper reads cycles in block order with their rides and deload flag")
    @MainActor
    func sr_08589861_ak_tstt_modelWrapper() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = TrainingBlock()
        let first = TrainingCycle(); first.name = "W1"; first.sortOrder = 0
        let second = TrainingCycle(); second.name = "Deload"; second.sortOrder = 1; second.isDeload = true
        let lift = TrainingDay(); lift.date = date(1, hour: 9); lift.status = .completed
        let spin = TrainingDay(); spin.date = date(1, hour: 17); spin.sessionType = .cycling
        let easy = TrainingDay(); easy.date = date(8)
        context.insert(block)
        for cycle in [first, second] { context.insert(cycle); cycle.block = block }
        for day in [lift, spin] { context.insert(day); day.cycle = first }
        context.insert(easy); easy.cycle = second

        let strip = BlockWeekStrip.strip(block: block, today: date(1), calendar: calendar)
        #expect(strip.weeks.map(\.name) == ["W1", "Deload"])
        #expect(strip.weeks[0].entries.map(\.kind) == [.strength, .ride])
        #expect(strip.weeks[1].isDeload)
        #expect(strip.weeks[0].isCurrent)
        #expect(strip.done == 1)
    }
}
