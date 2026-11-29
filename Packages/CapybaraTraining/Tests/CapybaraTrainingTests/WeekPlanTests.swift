import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `WeekPlan` (issue #517): the week bar and the rule for moving a session to another day.
@Suite("WeekPlan")
struct WeekPlanTests {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// Monday 2026-11-23 00:00 (+01:00) plus `day` days and `hour` hours.
    private static func date(_ day: Int, hour: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400 + hour * 3_600))
    }

    private func strength(_ day: Int, hour: Int = 18, status: TrainingDayStatus = .planned) -> WeekPlan.Candidate {
        WeekPlan.Candidate(id: UUID(), date: Self.date(day, hour: hour), status: status, isCycling: false)
    }

    private func ride(_ day: Int, hard: Bool = false, started: Bool = false) -> WeekPlan.Candidate {
        WeekPlan.Candidate(
            id: UUID(), date: Self.date(day, hour: 7), status: .planned, isStarted: started,
            isCycling: true, isHardRide: hard
        )
    }

    @Test("Two Monday-to-Sunday weeks from today's week, sessions on their days, strength first")
    func sr_74e64d6e_ak_c6h7_weeksLayout() {
        let monday = strength(0)
        let wednesdayRide = ride(2)
        let wednesdayStrength = strength(2)
        let nextFriday = strength(11)
        let outside = strength(14)
        let weeks = WeekPlan.weeks(
            of: [outside, nextFriday, wednesdayRide, wednesdayStrength, monday],
            today: Self.date(2, hour: 12), calendar: Self.calendar
        )
        #expect(weeks.count == 2)
        #expect(weeks[0].start == Self.date(0))
        #expect(weeks[1].start == Self.date(7))
        #expect(weeks[0].days.map(\.weekday) == Array(0..<7))
        #expect(weeks[0].days[0].sessions.map(\.id) == [monday.id])
        #expect(weeks[0].days[2].sessions.map(\.id) == [wednesdayStrength.id, wednesdayRide.id])
        #expect(weeks[0].days[2].isToday)
        #expect(weeks[0].days.filter(\.isToday).count == 1)
        #expect(weeks[1].days[4].sessions.map(\.id) == [nextFriday.id])
        #expect(!weeks.flatMap(\.days).flatMap(\.sessions).contains { $0.id == outside.id })
    }

    @Test("A planned session moves to any other day of its week from today on")
    func sr_74e64d6e_ak_nh1g_targetsWithinWeekFromToday() {
        let thursday = strength(3)
        let targets = WeekPlan.targets(for: thursday, today: Self.date(1, hour: 9), calendar: Self.calendar)
        #expect(targets == [1, 2, 4, 5, 6].map { Self.date($0) })
        #expect(WeekPlan.canMove(thursday, to: Self.date(5, hour: 20), today: Self.date(1), calendar: Self.calendar))
        // Never across the week boundary, never into the past, never onto its own day.
        #expect(!WeekPlan.canMove(thursday, to: Self.date(7), today: Self.date(1), calendar: Self.calendar))
        #expect(!WeekPlan.canMove(thursday, to: Self.date(0), today: Self.date(1), calendar: Self.calendar))
        #expect(!WeekPlan.canMove(thursday, to: Self.date(3), today: Self.date(1), calendar: Self.calendar))
    }

    @Test("Trained, skipped or started sessions don't move")
    func sr_74e64d6e_ak_hdh0_loggedSessionsStay() {
        let today = Self.date(0)
        #expect(WeekPlan.targets(for: strength(2, status: .completed), today: today, calendar: Self.calendar).isEmpty)
        #expect(WeekPlan.targets(for: strength(2, status: .skipped), today: today, calendar: Self.calendar).isEmpty)
        #expect(WeekPlan.targets(for: ride(2, started: true), today: today, calendar: Self.calendar).isEmpty)
    }

    @Test("Moving keeps the time of day")
    func sr_74e64d6e_ak_nh1g_movedKeepsTime() {
        let moved = WeekPlan.moved(Self.date(3, hour: 18), to: Self.date(5, hour: 2), calendar: Self.calendar)
        #expect(moved == Self.date(5, hour: 18))
    }

    @Test("Strength next to a hard ride is flagged; an easy ride or a skipped session is not")
    func sr_434d6533_ak_vyj9_sameDayHint() {
        let hard = WeekPlan.weeks(of: [strength(1), ride(1, hard: true)], today: Self.date(0), calendar: Self.calendar)
        #expect(hard[0].days[1].hasStrengthAndHardRide)
        let easy = WeekPlan.weeks(of: [strength(1), ride(1)], today: Self.date(0), calendar: Self.calendar)
        #expect(!easy[0].days[1].hasStrengthAndHardRide)
        let skipped = WeekPlan.weeks(
            of: [strength(1, status: .skipped), ride(1, hard: true)], today: Self.date(0), calendar: Self.calendar
        )
        #expect(!skipped[0].days[1].hasStrengthAndHardRide)
    }

    @Test("A ride is hard with 5 minutes at threshold or more, or any VO2max-and-above part")
    func sr_434d6533_ak_zmbk_hardRide() {
        #expect(WeekPlan.isHard(ride: [(600, 0.65), (300, 0.95)]))
        #expect(!WeekPlan.isHard(ride: [(3_600, 0.7), (240, 0.95)]))
        #expect(WeekPlan.isHard(ride: [(1_800, 0.6), (30, 1.5)]))
        #expect(!WeekPlan.isHard(ride: [(3_600, nil)]))
        #expect(!WeekPlan.isHard(ride: []))
    }
}

@Suite("WeekPlan — integration")
@MainActor
struct WeekPlanIntegrationTests {

    @Test("move puts the day on the target date and keeps its time; a library interval ride is hard")
    func sr_74e64d6e_ak_nh1g_sr_434d6533_ak_zmbk_moveAndHardness() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.date = Date(timeIntervalSince1970: 1_795_388_400 + 18 * 3_600)
        context.insert(day)
        let target = Date(timeIntervalSince1970: 1_795_388_400 + 2 * 86_400)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        WeekPlan.move(day, to: target, calendar: calendar)
        #expect(day.date == target.addingTimeInterval(18 * 3_600))
        #expect(!WeekPlan.candidate(for: day).isHardRide)

        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideTemplateId = "threshold-3x8"
        context.insert(ride)
        #expect(ride.rideTemplate != nil)
        #expect(WeekPlan.candidate(for: ride).isHardRide)
    }
}
