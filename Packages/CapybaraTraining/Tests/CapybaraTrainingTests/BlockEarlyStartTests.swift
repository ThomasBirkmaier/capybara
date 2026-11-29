import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// "Start now" for a scheduled block (issue #784): the first session moves onto today, the rest of
/// the plan and the start date stay, and the block running until then is closed.
@Suite("BlockEarlyStart")
@MainActor
struct BlockEarlyStartTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    private func date(_ month: Int, _ day: Int, hour: Int = 12) -> Date {
        let components = DateComponents(year: 2026, month: month, day: day, hour: hour)
        guard let date = calendar.date(from: components) else {
            Issue.record("invalid fixture date \(month)-\(day)")
            return Date()
        }
        return date
    }

    /// Sunday evening, two days before the block's first session.
    private var today: Date { date(11, 29, hour: 17) }

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let block: TrainingBlock
        let running: TrainingBlock
        /// Tuesday's ride (07:00), Tuesday's strength (18:00), Thursday's strength (18:00).
        let ride: TrainingDay
        let first: TrainingDay
        let second: TrainingDay
    }

    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Alex"; context.insert(profile)

        // The block running until now, started three weeks ago.
        let running = TrainingBlock(); running.name = "Old"; running.profile = profile; context.insert(running)
        running.startDate = calendar.startOfDay(for: date(11, 9))
        let oldCycle = TrainingCycle(); oldCycle.block = running; context.insert(oldCycle)
        let oldDay = TrainingDay(); oldDay.date = date(11, 9, hour: 18); oldDay.cycle = oldCycle
        oldDay.status = .completed
        context.insert(oldDay)
        let openDay = TrainingDay(); openDay.date = date(12, 2, hour: 18); openDay.cycle = oldCycle
        context.insert(openDay)

        // The scheduled block: starts Tuesday, 1 December.
        let block = TrainingBlock(); block.name = "New"; block.profile = profile; context.insert(block)
        block.startDate = calendar.startOfDay(for: date(12, 1))
        block.isPlanningFinished = true
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let ride = TrainingDay(); ride.date = date(12, 1, hour: 7); ride.sessionType = .cycling; ride.cycle = cycle
        let first = TrainingDay(); first.date = date(12, 1, hour: 18); first.cycle = cycle
        let second = TrainingDay(); second.date = date(12, 3, hour: 18); second.cycle = cycle
        for day in [ride, first, second] { context.insert(day) }
        try context.save()
        return Fixture(
            container: container, context: context, block: block, running: running,
            ride: ride, first: first, second: second
        )
    }

    @Test("Start now moves the first session to today and keeps the rest of the plan")
    func sr_d1bf4e0a_ak_h9gd_firstSessionMovesToToday() throws {
        let fixture = try makeFixture()
        #expect(BlockLifecycle.isScheduled(fixture.block.lifecycleCandidate, today: today, calendar: calendar))
        #expect(fixture.block.earlyStartAvailability(
            sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ) == .allowed)

        let moved = fixture.block.startEarly(
            sessionDayIDs: [nil, nil], today: today, calendar: calendar
        )

        #expect(moved?.id == fixture.first.id)
        #expect(fixture.first.date == date(11, 29, hour: 18))
        #expect(fixture.ride.date == date(12, 1, hour: 7))
        #expect(fixture.second.date == date(12, 3, hour: 18))
        #expect(fixture.block.startDate == calendar.startOfDay(for: date(12, 1)))
        #expect(BlockLifecycle.isActive(fixture.block.lifecycleCandidate, today: today, calendar: calendar))
        let entries = PlanOverview.entries(of: [fixture.block, fixture.running], profileID: fixture.block.profile?.id)
        #expect(PlanOverview.runningID(in: entries, today: today, calendar: calendar) == fixture.block.id)
    }

    @Test("Start now leaves the block that was running open, under earlier blocks")
    func sr_d1bf4e0a_ak_xgf4_runningBlockStaysOpen() throws {
        let fixture = try makeFixture()
        let blocks = [fixture.block, fixture.running]
        let entries = { PlanOverview.entries(of: blocks, profileID: fixture.block.profile?.id) }
        #expect(PlanOverview.runningID(in: entries(), today: today, calendar: calendar) == fixture.running.id)

        fixture.block.startEarly(
            sessionDayIDs: [nil, nil], today: today, calendar: calendar
        )

        #expect(fixture.running.isClosed == nil)
        #expect(BlockLifecycle.isOpen(fixture.running.lifecycleCandidate))
        let sections = PlanOverview.sections(of: entries(), today: today, calendar: calendar)
        #expect(sections.earlier.contains(fixture.running.id))
        #expect(InterchangeExportBuilder.blockStatus(fixture.block) == .active)
        #expect(PlanOverview.runningID(in: entries(), today: today, calendar: calendar) == fixture.block.id)
    }

    @Test("Start now is refused while a session runs, after training, for a draft or a started block")
    func sr_d1bf4e0a_ak_wyrr_refusedCases() throws {
        let fixture = try makeFixture()
        let block = fixture.block

        // A workout or ride of any block holds the slot.
        #expect(block.earlyStartAvailability(
            sessionDayIDs: [UUID(), nil], today: today, calendar: calendar
        ) == .sessionRunning)
        #expect(block.earlyStartAvailability(
            sessionDayIDs: [nil, UUID()], today: today, calendar: calendar
        ) == .sessionRunning)
        #expect(block.startEarly(
            sessionDayIDs: [nil, UUID()], today: today, calendar: calendar
        ) == nil)
        #expect(fixture.first.date == date(12, 1, hour: 18))
        #expect(fixture.running.isClosed == nil)

        // A draft never starts this way.
        block.returnToDraft()
        #expect(block.earlyStartAvailability(sessionDayIDs: [nil, nil], today: today, calendar: calendar)
                == .notApplicable)
        block.schedule()

        // Something of it is trained.
        fixture.ride.status = .skipped
        #expect(block.earlyStartAvailability(sessionDayIDs: [nil, nil], today: today, calendar: calendar)
                == .notApplicable)
        fixture.ride.status = .planned

        // It has begun already: its first day has come.
        #expect(block.earlyStartAvailability(
            sessionDayIDs: [nil, nil], today: date(12, 1, hour: 6), calendar: calendar
        ) == .notApplicable)
        #expect(block.startEarly(
            sessionDayIDs: [nil, nil], today: date(12, 1, hour: 6), calendar: calendar
        ) == nil)
        #expect(fixture.first.date == date(12, 1, hour: 18))
        #expect(fixture.ride.date == date(12, 1, hour: 7))
        #expect(fixture.running.isClosed == nil)
    }

    @Test("Start now moves the first strength session, not a ride planned before it")
    func sr_d1bf4e0a_ak_f0dk_strengthBeforeRide() {
        let ride = BlockEarlyStart.Session(id: UUID(), date: date(12, 1, hour: 7), status: .planned, isCycling: true)
        let strength = BlockEarlyStart.Session(
            id: UUID(), date: date(12, 1, hour: 18), status: .planned, isCycling: false
        )
        let later = BlockEarlyStart.Session(id: UUID(), date: date(12, 3), status: .planned, isCycling: false)
        #expect(BlockEarlyStart.firstSessionID(of: [later, ride, strength], calendar: calendar) == strength.id)
        // Issue #788: a ride on Tuesday doesn't come before Friday's strength session.
        let friday = BlockEarlyStart.Session(
            id: UUID(), date: date(12, 4, hour: 18), status: .planned, isCycling: false
        )
        #expect(BlockEarlyStart.firstSessionID(of: [ride, friday], calendar: calendar) == friday.id)
        // Only a block without a strength session moves its first ride.
        let thursdayRide = BlockEarlyStart.Session(id: UUID(), date: date(12, 3), status: .planned, isCycling: true)
        #expect(BlockEarlyStart.firstSessionID(of: [thursdayRide, ride], calendar: calendar) == ride.id)
    }

    @Test("A day started early has its own date as the lower edge of its range")
    func sr_31b4e21d_ak_tkry_earlyStartedDayFloorsAtItsOwnDate() {
        let bounds = TrainingDayDateBounds.bounds(
            for: date(11, 29, hour: 18),
            others: [(date: date(12, 3, hour: 18), status: .planned)],
            blockStart: calendar.startOfDay(for: date(12, 1)),
            calendar: calendar
        )
        #expect(bounds.lower == calendar.startOfDay(for: date(11, 29)))
        #expect(bounds.upper == calendar.startOfDay(for: date(12, 2)))
    }
}
