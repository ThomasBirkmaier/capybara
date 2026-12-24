import Foundation
import SwiftData
import Testing
import CapybaraDesignTokens
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #962: the "This week" widget's snapshot, built from the running block.
@Suite("WeekSnapshotBuilder")
@MainActor
struct WeekSnapshotBuilderTests {

    /// A fixed UTC Gregorian calendar so weekday math never depends on the test machine.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Monday, 14 Dec 2026, 00:00 UTC, plus `days` and `hour`.
    private func date(_ days: Int, hour: Int = 0) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)) ?? Date()
        return calendar.date(byAdding: DateComponents(day: days, hour: hour), to: monday) ?? monday
    }

    /// Wednesday, 16 Dec 2026, 10:00 UTC.
    private var wednesday: Date { date(2, hour: 10) }

    private func candidate(
        _ days: Int, _ status: TrainingDayStatus = .planned, ride: String? = nil, minute: Int? = nil
    ) -> WeekSnapshotBuilder.Candidate {
        WeekSnapshotBuilder.Candidate(
            date: date(days), status: status, isCycling: ride != nil, rideName: ride ?? "", startMinute: minute
        )
    }

    private func build(_ days: [WeekSnapshotBuilder.Candidate], theme: String? = nil) -> WeekSnapshot {
        WeekSnapshotBuilder.snapshot(
            days: days, themeRawValue: theme, strengthTitle: "Strength", rideTitle: "Ride",
            now: wednesday, calendar: calendar
        )
    }

    @discardableResult
    private func day(
        _ days: Int, _ status: TrainingDayStatus, ride: String? = nil, in cycle: TrainingCycle, context: ModelContext
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = date(days)
        day.status = status
        if let ride {
            day.sessionType = .cycling
            day.rideName = ride
        }
        day.cycle = cycle
        context.insert(day)
        return day
    }

    @Test("The running block's week: done, missed, today and still to do")
    func sr_1e8eb9_ak_snnq_weekOfTheRunningBlock() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        let block = TrainingBlock()
        block.name = "Base"
        block.startDate = date(0)
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        context.insert(cycle)
        day(0, .completed, ride: "Endurance", in: cycle, context: context)
        day(1, .planned, in: cycle, context: context)
        day(4, .planned, in: cycle, context: context)
        try context.save()

        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        let snapshot = WeekSnapshotBuilder.snapshot(
            blocks: blocks, profileID: profile.id, themeRawValue: "lavender", strengthTitle: "Strength",
            rideTitle: "Ride", now: wednesday, calendar: calendar
        )
        let week = snapshot.week(at: wednesday, calendar: calendar)
        #expect(week.map(\.mark) == [
            .done(isRide: true), .missed(isRide: false), .rest, .rest, .planned(isRide: false), .rest, .rest
        ])
        #expect(week.map(\.isToday) == [false, false, true, false, false, false, false])
        #expect(snapshot.weekStart == date(0))
        #expect(snapshot.sessions.first?.title == "Endurance")
    }

    @Test("Done days of a block that closed itself and free rides still show; a draft's don't (review 55)")
    func sr_1e8eb9_ak_qd8m_doneDaysOutsideTheRunningBlock() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        func block(_ name: String, planningFinished: Bool = true, freeRides: Bool = false) -> TrainingCycle {
            let block = TrainingBlock()
            block.name = name
            block.startDate = date(-7)
            block.profile = profile
            block.isPlanningFinished = planningFinished
            block.holdsFreeRides = freeRides
            context.insert(block)
            let cycle = TrainingCycle()
            cycle.block = block
            context.insert(cycle)
            return cycle
        }
        let finished = block("Finished")
        day(-5, .completed, in: finished, context: context)
        day(0, .completed, in: finished, context: context)
        let draft = block("Draft", planningFinished: false)
        day(1, .completed, in: draft, context: context)
        day(3, .planned, in: draft, context: context)
        day(2, .completed, ride: "Endurance", in: block("", freeRides: true), context: context)
        try context.save()

        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        let snapshot = WeekSnapshotBuilder.snapshot(
            blocks: blocks, profileID: profile.id, themeRawValue: nil, strengthTitle: "Strength",
            rideTitle: "Ride", now: wednesday, calendar: calendar
        )
        let week = snapshot.week(at: wednesday, calendar: calendar)
        #expect(week.map(\.mark) == [
            .done(isRide: false), .rest, .done(isRide: true), .rest, .rest, .rest, .rest
        ])
    }

    @Test("The next session is the Thursday ride at 18:00, named as planned")
    func sr_1e8eb9_ak_frgk_nextSessionWithTitleAndTime() {
        let snapshot = build([
            candidate(4), candidate(3, ride: "Threshold", minute: 18 * 60), candidate(0, .completed)
        ])
        let next = snapshot.nextSession(at: wednesday, calendar: calendar)
        #expect(next?.title == "Threshold")
        #expect(next?.isRide == true)
        #expect(next?.startMinute == 18 * 60)
        // A ride without a name reads "Ride"; a strength day "Strength".
        let unnamed = build([candidate(3, ride: ""), candidate(4)])
        #expect(unnamed.sessions.map(\.title) == ["Ride", "Strength"])
    }

    @Test("The snapshot carries the chosen scheme")
    func sr_1e8eb9_ak_j6q6_snapshotCarriesTheScheme() {
        #expect(build([], theme: "fjord").theme == .fjord)
        #expect(build([], theme: nil).theme == .lavender)
    }

    @Test("Two weeks from Monday are covered, and a later next session joins them")
    func sr_1e8eb9_ak_w0q0_twoWeeksAndALaterNext() {
        let covered = build([candidate(-3, .completed), candidate(0, .completed), candidate(13), candidate(14)])
        #expect(covered.sessions.map(\.day) == [date(0), date(13)])
        // Nothing left in the two weeks: the next planned session after them is kept.
        let later = build([candidate(1, .completed), candidate(20), candidate(25)])
        #expect(later.sessions.map(\.day) == [date(1), date(20)])
        #expect(later.nextSession(at: wednesday, calendar: calendar)?.day == date(20))
    }

    @Test("A start time is kept only for a session still to do")
    func sr_1e8eb9_ak_frgk_startTimeOnlyWhilePlanned() {
        let snapshot = build([candidate(0, .completed, minute: 420), candidate(3, minute: 420)])
        #expect(snapshot.sessions.map(\.startMinute) == [nil, 420])
    }
}
