import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Moving a planned session in the plan (issue #788): strength keeps its order among strength,
/// rides have none, today is the floor before the block's start, and a move onto today starts a
/// scheduled block.
@Suite("SessionMove")
@MainActor
struct SessionMoveTests {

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

    private func startOfDay(_ month: Int, _ day: Int) -> Date {
        calendar.startOfDay(for: date(month, day))
    }

    /// Sunday afternoon; the block starts on Tuesday.
    private var today: Date { date(11, 29, hour: 14) }

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let block: TrainingBlock
        let running: TrainingBlock
        /// Tuesday's ride, Friday's strength (day 1), Saturday's ride, Monday's strength (day 2).
        let tuesdayRide: TrainingDay
        let friday: TrainingDay
        let saturdayRide: TrainingDay
        let monday: TrainingDay
    }

    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Anna"; context.insert(profile)

        let running = TrainingBlock(); running.name = "Old"; running.profile = profile; context.insert(running)
        running.startDate = startOfDay(11, 2)
        let oldCycle = TrainingCycle(); oldCycle.block = running; context.insert(oldCycle)
        let oldDay = TrainingDay(); oldDay.date = date(11, 2, hour: 18); oldDay.cycle = oldCycle
        oldDay.status = .completed
        let openDay = TrainingDay(); openDay.date = date(12, 2, hour: 18); openDay.cycle = oldCycle
        for day in [oldDay, openDay] { context.insert(day) }

        let block = TrainingBlock(); block.name = "New"; block.profile = profile; context.insert(block)
        block.startDate = startOfDay(12, 1)
        block.isPlanningFinished = true
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        func session(_ month: Int, _ day: Int, ride: Bool) -> TrainingDay {
            let session = TrainingDay()
            session.date = date(month, day, hour: ride ? 7 : 18)
            if ride { session.sessionType = .cycling }
            session.cycle = cycle
            context.insert(session)
            return session
        }
        let fixture = Fixture(
            container: container, context: context, block: block, running: running,
            tuesdayRide: session(12, 1, ride: true), friday: session(12, 4, ride: false),
            saturdayRide: session(12, 5, ride: true), monday: session(12, 7, ride: false)
        )
        try context.save()
        return fixture
    }

    @Test("A strength session stays between its strength neighbours; rides don't fence it")
    func sr_1383e87b_ak_rw3c_strengthFencedOnlyByStrength() throws {
        let range = SessionMove.range(
            current: date(12, 9, hour: 18),
            strengthNeighbours: [(date: date(12, 4, hour: 18), status: .planned),
                                 (date: date(12, 14, hour: 18), status: .planned)],
            blockStart: startOfDay(12, 1), today: today, calendar: calendar
        )
        #expect(range.lower == startOfDay(12, 5))
        #expect(range.upper == startOfDay(12, 13))

        let fixture = try makeFixture()
        // Monday's strength (day 2) may go back past Saturday's ride, not before Friday (day 1).
        let monday = fixture.monday.moveRange(today: today, calendar: calendar)
        #expect(monday.lower == startOfDay(12, 5))
        #expect(monday.upper == nil)
        #expect(fixture.monday.moveInPlan(
            to: date(12, 5), sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ))
        #expect(fixture.monday.date == date(12, 5, hour: 18))
    }

    @Test("The first strength session reaches back to today; a ride has no order or upper limit")
    func sr_1383e87b_ak_t8vq_floorIsTodayBeforeTheStart() throws {
        let fixture = try makeFixture()
        let friday = fixture.friday.moveRange(today: today, calendar: calendar)
        #expect(friday.lower == startOfDay(11, 29))
        #expect(friday.upper == startOfDay(12, 6))
        #expect(!SessionMove.contains(friday, date(11, 28), calendar: calendar))

        let ride = fixture.saturdayRide.moveRange(today: today, calendar: calendar)
        #expect(ride.lower == startOfDay(11, 29))
        #expect(ride.upper == nil)
        // Before Friday's strength session and after Monday's: no order for a ride.
        #expect(SessionMove.contains(ride, date(12, 2), calendar: calendar))
        #expect(SessionMove.contains(ride, date(12, 20), calendar: calendar))
    }

    @Test("Moving a session onto today starts the block, never while a session runs; the old one stays open")
    func sr_1383e87b_ak_skt9_moveOntoTodayStartsTheBlock() throws {
        let fixture = try makeFixture()
        #expect(BlockLifecycle.isScheduled(fixture.block.lifecycleCandidate, today: today, calendar: calendar))
        #expect(fixture.friday.moveStartsBlock(to: today, today: today, calendar: calendar))
        #expect(!fixture.friday.moveStartsBlock(to: date(12, 2), today: today, calendar: calendar))

        // A workout or ride holds the slot: refused, nothing changes.
        #expect(!fixture.friday.moveInPlan(
            to: today, sessionDayIDs: [UUID(), nil], today: today, calendar: calendar
        ))
        #expect(fixture.friday.date == date(12, 4, hour: 18))
        #expect(fixture.running.isClosed == nil)

        // A move later in the plan doesn't start anything, even with a session running.
        #expect(fixture.saturdayRide.moveInPlan(
            to: date(12, 6), sessionDayIDs: [UUID(), nil], today: today, calendar: calendar
        ))
        #expect(fixture.running.isClosed == nil)

        #expect(fixture.friday.moveInPlan(
            to: today, sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ))
        #expect(fixture.friday.date == date(11, 29, hour: 18))
        #expect(fixture.tuesdayRide.date == date(12, 1, hour: 7))
        #expect(fixture.block.startDate == startOfDay(12, 1))
        #expect(BlockLifecycle.isActive(fixture.block.lifecycleCandidate, today: today, calendar: calendar))
        #expect(fixture.running.isClosed == nil)
        let entries = PlanOverview.entries(of: [fixture.block, fixture.running], profileID: fixture.block.profile?.id)
        #expect(PlanOverview.runningID(in: entries, today: today, calendar: calendar) == fixture.block.id)
    }

    @Test("A started or logged session, or a day outside the range, doesn't move in the plan")
    func sr_1383e87b_ak_wwvq_refusedMoves() throws {
        let fixture = try makeFixture()
        // Outside the range: before today, and Monday (day 2) before Friday (day 1).
        #expect(!fixture.friday.moveInPlan(
            to: date(11, 28), sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ))
        #expect(!fixture.monday.moveInPlan(
            to: date(12, 3), sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ))

        // Started.
        fixture.monday.startedAt = date(12, 7, hour: 18)
        #expect(!fixture.monday.canMoveInPlan)
        fixture.monday.startedAt = nil

        // A logged set.
        let exercise = PlannedExercise()
        exercise.day = fixture.friday
        fixture.context.insert(exercise)
        #expect(fixture.friday.canMoveInPlan)
        let set = LoggedSet()
        set.exercise = exercise
        fixture.context.insert(set)
        // Issue #919: an empty row (a session only opened) doesn't hold the day; a weight does.
        #expect(fixture.friday.canMoveInPlan)
        set.weight = 60
        #expect(!fixture.friday.canMoveInPlan)
        #expect(!fixture.friday.moveInPlan(
            to: date(12, 5), sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ))
        #expect(fixture.friday.date == date(12, 4, hour: 18))

        // A closed block's sessions stay.
        #expect(fixture.monday.canMoveInPlan)
        fixture.block.isClosed = true
        #expect(!fixture.monday.canMoveInPlan)
    }

    @Test("A planned session on today offers Start from its plan once its block runs")
    func sr_0e1a46ff_ak_bn66_startFromPlanOnItsDay() throws {
        let fixture = try makeFixture()
        // Scheduled block: Friday isn't today, and the block doesn't run yet.
        #expect(!fixture.friday.startsFromPlan(today: today, calendar: calendar))

        // Moved onto today: the block runs and the session offers Start; the others don't.
        #expect(fixture.friday.moveInPlan(
            to: today, sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ))
        #expect(fixture.friday.startsFromPlan(today: today, calendar: calendar))
        #expect(!fixture.monday.startsFromPlan(today: today, calendar: calendar))
        #expect(!fixture.friday.startsFromPlan(today: date(11, 30, hour: 9), calendar: calendar))

        // Done or skipped: no Start.
        fixture.friday.status = .completed
        #expect(!fixture.friday.startsFromPlan(today: today, calendar: calendar))
        fixture.friday.status = .skipped
        #expect(!fixture.friday.startsFromPlan(today: today, calendar: calendar))
    }

    @Test("In the week bar, a move onto today that starts the block is asked first, and refused while a session runs")
    func sr_1383e87b_ak_bcx8_weekBarAsksBeforeStartingTheBlock() throws {
        let fixture = try makeFixture()
        // The bar moves within the session's week: Monday 30 November, the day before the block starts.
        let today = date(11, 30, hour: 14)
        #expect(WeekPlan.barMove(
            fixture.friday, to: today, sessionDayIDs: [nil, nil], today: today, calendar: calendar
        ) == .startsBlock)
        #expect(WeekPlan.barMove(
            fixture.friday, to: today, sessionDayIDs: [UUID(), nil], today: today, calendar: calendar
        ) == .refused)
        // Asking moves nothing.
        #expect(fixture.friday.date == date(12, 4, hour: 18))
        #expect(WeekPlan.barMove(
            fixture.saturdayRide, to: date(12, 6), sessionDayIDs: [UUID(), nil], today: today, calendar: calendar
        ) == .moves)
    }
}
