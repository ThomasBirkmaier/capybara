import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `BlockLifecycle` driven off a real SwiftData block: auto-close as a pure derivation off
/// `SessionLogStore`-mutated day statuses (never written by `finish`/`skip`), and the manual
/// pin (`TrainingBlock.isClosed`) overriding that derivation on reopen/re-completion.
@Suite("BlockLifecycle — integration")
@MainActor
struct BlockLifecycleIntegrationTests {

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let block: TrainingBlock
        let days: [TrainingDay]

        func makeContext() -> SessionContext {
            SessionContext(context: context, allMetrics: [], snapshots: [], increment: 2.5)
        }

        func candidate() -> BlockLifecycle.Candidate {
            let dayCandidates = days.map {
                BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
            }
            return BlockLifecycle.Candidate(
                id: block.id, isArchived: block.isArchived, isClosed: block.isClosed,
                isCompleted: BlockProgress.isCompleted(days: dayCandidates),
                isPlanningFinished: block.isPlanningFinished,
                firstDay: min(block.startDate, days.map(\.date).min() ?? block.startDate)
            )
        }
    }

    /// A block with two `.planned` days, no exercises — `finish`/`skip`/`reopen` only touch
    /// day status/duration, so the fixture needs nothing else.
    private func makeFixture(dayCount: Int = 2) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)
        let block = TrainingBlock(); block.profile = profile; context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)

        var days: [TrainingDay] = []
        for index in 0..<dayCount {
            let day = TrainingDay()
            day.cycle = cycle
            day.date = Date().addingTimeInterval(TimeInterval(index) * 86400)
            context.insert(day)
            days.append(day)
        }
        try context.save()
        return Fixture(container: container, context: context, block: block, days: days)
    }

    @Test("A block pinned closed or archived stays closed without walking its days")
    func sr_0ad51262_ak_jt5r_pinnedClosedSkipsTheDays() throws {
        let fixture = try makeFixture()
        fixture.block.isClosed = true
        #expect(BlockLifecycle.isClosed(fixture.block.lifecycleCandidate))
        #expect(fixture.block.lifecycleCandidate.firstDay == fixture.block.startDate)
        fixture.block.isClosed = nil
        fixture.block.isArchived = true
        #expect(BlockLifecycle.isClosed(fixture.block.lifecycleCandidate))
        fixture.block.isArchived = false
        #expect(BlockLifecycle.isOpen(fixture.block.lifecycleCandidate))
        #expect(fixture.block.lifecycleCandidate == fixture.candidate())
    }

    @Test("Finishing/skipping every day auto-closes the block without writing isClosed")
    func sr_0ad51262_ak_r7wv_autoCloseIsAPureDerivation() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(fixture.days[0], duration: 1800, in: ctx)
        store.skip(fixture.days[1], in: ctx)

        #expect(fixture.block.isClosed == nil)
        #expect(BlockProgress.isCompleted(days: fixture.days.map {
            BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
        }))
        #expect(BlockLifecycle.isClosed(fixture.candidate()))
    }

    @Test("Reopening one day of an auto-closed block re-opens it (still no isClosed write)")
    func sr_0ad51262_ak_r7wv_reopeningADayReopensAnAutoClosedBlock() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(fixture.days[0], duration: 1800, in: ctx)
        store.finish(fixture.days[1], duration: 1800, in: ctx)
        #expect(BlockLifecycle.isClosed(fixture.candidate()))

        store.reopen(fixture.days[1], in: ctx)

        #expect(fixture.block.isClosed == nil)
        #expect(!BlockProgress.isCompleted(days: fixture.days.map {
            BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
        }))
        #expect(BlockLifecycle.isOpen(fixture.candidate()))
    }

    @Test("A manually-reopened (pinned-open) block stays open even after being trained to completion again")
    func sr_0ad51262_ak_z520_pinnedOpenStaysOpenAfterReCompletion() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(fixture.days[0], duration: 1800, in: ctx)
        store.finish(fixture.days[1], duration: 1800, in: ctx)
        #expect(BlockLifecycle.isClosed(fixture.candidate()))

        // Manual Reopen: clears the flag to the "pinned open" state.
        fixture.block.isClosed = false
        #expect(BlockLifecycle.isOpen(fixture.candidate()))

        // Re-completing every day again would normally auto-close (nil case) — the pin
        // must override that derivation.
        store.reopen(fixture.days[1], in: ctx)
        store.finish(fixture.days[1], duration: 1800, in: ctx)
        #expect(BlockProgress.isCompleted(days: fixture.days.map {
            BlockProgress.DayCandidate(id: $0.id, date: $0.date, status: $0.status)
        }))
        #expect(fixture.block.isClosed == false)
        #expect(BlockLifecycle.isOpen(fixture.candidate()))
        #expect(!BlockLifecycle.isClosed(fixture.candidate()))
    }

    @Test("TrainingBlock.lifecycleCandidate matches the hand-built candidate at every stage")
    func sr_597e237f_ak_gy49_lifecycleCandidateMatchesManualConstruction() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        // All days still planned: not completed, not closed.
        #expect(fixture.block.lifecycleCandidate == fixture.candidate())
        #expect(!fixture.block.lifecycleCandidate.isCompleted)

        store.finish(fixture.days[0], duration: 1800, in: ctx)
        store.finish(fixture.days[1], duration: 1800, in: ctx)

        // Every day finished: the shared mapper must agree with the manual construction and
        // correctly derive completion/closed off the freshly-materialized days.
        #expect(fixture.block.lifecycleCandidate == fixture.candidate())
        #expect(fixture.block.lifecycleCandidate.isCompleted)
        #expect(BlockLifecycle.isClosed(fixture.block.lifecycleCandidate))
    }

    // MARK: - Draft / scheduled / started (issues #213, #515, #574)

    @Test("A draft (isPlanningFinished = false) never starts, even with its days today")
    func sr_597e237f_ak_gy49_newBlockIsInPlanning() throws {
        let fixture = try makeFixture()
        fixture.block.isPlanningFinished = false

        #expect(fixture.block.lifecycleCandidate == fixture.candidate())
        #expect(BlockLifecycle.isInPlanning(fixture.block.lifecycleCandidate))
        #expect(!BlockLifecycle.isActive(fixture.block.lifecycleCandidate))
    }

    @Test("\"Schedule block\" turns a draft whose first day has come into a started block, day statuses untouched")
    func sr_597e237f_ak_shx0_finishingPlanningMovesToActive() throws {
        let fixture = try makeFixture()
        fixture.block.isPlanningFinished = false
        SessionLogStore().finish(fixture.days[0], duration: 1800, in: fixture.makeContext())
        #expect(BlockLifecycle.isInPlanning(fixture.block.lifecycleCandidate))

        // The app's "Schedule block" action.
        fixture.block.schedule()
        try fixture.context.save()

        #expect(fixture.block.lifecycleCandidate == fixture.candidate())
        #expect(BlockLifecycle.isActive(fixture.block.lifecycleCandidate))
        #expect(!BlockLifecycle.isInPlanning(fixture.block.lifecycleCandidate))
        #expect(fixture.days[0].status == .completed)
    }

    @Test("Back to draft applies to a scheduled block while nothing of it is trained, not once it started (#574)")
    func sr_18c324ef_ak_hn2c_backToDraftOnlyBeforeTraining() throws {
        let fixture = try makeFixture()
        let block = fixture.block
        let today = Date()
        // Started (its days are today and tomorrow): stays started.
        #expect(BlockLifecycle.isActive(block.lifecycleCandidate, today: today))
        #expect(!BlockLifecycle.canReturnToDraft(block.lifecycleCandidate, hasTrainingRecord: false, today: today))

        // Scheduled for later: may go back.
        block.startDate = today.addingTimeInterval(3 * 86_400)
        for (index, day) in fixture.days.enumerated() {
            day.date = today.addingTimeInterval(TimeInterval(3 + index) * 86_400)
        }
        #expect(!block.hasTrainingRecord)
        #expect(BlockLifecycle.canReturnToDraft(
            block.lifecycleCandidate, hasTrainingRecord: block.hasTrainingRecord, today: today
        ))
        #expect(!BlockLifecycle.canSchedule(block.lifecycleCandidate))

        block.returnToDraft()
        #expect(BlockLifecycle.isDraft(block.lifecycleCandidate))
        #expect(BlockLifecycle.canSchedule(block.lifecycleCandidate))
        #expect(!BlockLifecycle.startsWhenScheduled(block.lifecycleCandidate, today: today))
        #expect(!BlockLifecycle.canReturnToDraft(block.lifecycleCandidate, hasTrainingRecord: false, today: today))

        // A skipped day keeps it scheduled.
        block.schedule()
        SessionLogStore().skip(fixture.days[0], in: fixture.makeContext())
        #expect(block.hasTrainingRecord)
        #expect(!BlockLifecycle.canReturnToDraft(
            block.lifecycleCandidate, hasTrainingRecord: block.hasTrainingRecord, today: today
        ))
    }

    @Test("A logged set on a day still open counts as training (#574)")
    func sr_18c324ef_ak_hn2c_loggedSetCountsAsTraining() throws {
        let fixture = try makeFixture()
        let exercise = PlannedExercise()
        exercise.day = fixture.days[0]
        fixture.context.insert(exercise)
        #expect(!fixture.block.hasTrainingRecord)

        // Issue #919: an empty row (a session only opened) isn't training; one with a weight is.
        let set = LoggedSet()
        set.exercise = exercise
        fixture.context.insert(set)
        #expect(!fixture.block.hasTrainingRecord)
        set.weight = 60
        #expect(fixture.days[0].status == .planned)
        #expect(fixture.block.hasTrainingRecord)
    }

    @Test("A scheduled block whose first day lies ahead is scheduled, not a draft (#574)")
    func sr_597e237f_ak_bx3d_futureScheduledBlock() throws {
        let fixture = try makeFixture()
        let today = Date()
        fixture.block.startDate = today.addingTimeInterval(3 * 86_400)
        for (index, day) in fixture.days.enumerated() {
            day.date = today.addingTimeInterval(TimeInterval(3 + index) * 86_400)
        }
        #expect(BlockLifecycle.isScheduled(fixture.block.lifecycleCandidate, today: today))
        #expect(!BlockLifecycle.isDraft(fixture.block.lifecycleCandidate))
        #expect(BlockLifecycle.isInPlanning(fixture.block.lifecycleCandidate, today: today))

        fixture.block.returnToDraft()
        #expect(!BlockLifecycle.isScheduled(fixture.block.lifecycleCandidate, today: today))
        #expect(BlockLifecycle.isDraft(fixture.block.lifecycleCandidate))
    }

    @Test("The first day is the earlier of the start date and the earliest day")
    func sr_597e237f_ak_tqxr_firstDayFollowsEarliestDay() throws {
        let fixture = try makeFixture()
        let today = Date()
        // Start date in the future, but a day was moved to today: the block has started.
        fixture.block.startDate = today.addingTimeInterval(5 * 86_400)
        fixture.days[0].date = today
        fixture.days[1].date = today.addingTimeInterval(6 * 86_400)
        #expect(BlockLifecycle.isActive(fixture.block.lifecycleCandidate, today: today))

        // Every day ahead: a draft.
        fixture.days[0].date = today.addingTimeInterval(5 * 86_400)
        #expect(BlockLifecycle.isInPlanning(fixture.block.lifecycleCandidate, today: today))
        #expect(fixture.block.lifecycleCandidate == fixture.candidate())
    }

    @Test("A pre-existing block (default isPlanningFinished = true, no migration) is Active")
    func sr_597e237f_ak_qjff_preExistingBlockDefaultsToActive() throws {
        let fixture = try makeFixture()
        // No write to isPlanningFinished — mirrors a block created before the flag existed.
        #expect(fixture.block.isPlanningFinished)
        #expect(BlockLifecycle.isActive(fixture.block.lifecycleCandidate))
    }

    @Test("Closing an Active block keeps every day's status, and Reopen brings it back as Active (issue #461)")
    func sr_0ad51262_ak_rn8y_closingAnActiveBlockKeepsDaysAndReopensActive() throws {
        let fixture = try makeFixture(dayCount: 3)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.finish(fixture.days[0], duration: 1800, in: ctx)
        store.skip(fixture.days[1], in: ctx)
        #expect(BlockLifecycle.isActive(fixture.candidate()))

        // What "Close block" writes (CurrentBlockScreen, PlanBlockScreen).
        fixture.block.isClosed = true
        try fixture.context.save()

        #expect(BlockLifecycle.isClosed(fixture.candidate()))
        #expect(fixture.days.map(\.status) == [.completed, .skipped, .planned])
        #expect(fixture.days[0].durationSeconds == 1800)

        // "Reopen" on an earlier block.
        fixture.block.isClosed = false
        #expect(BlockLifecycle.isActive(fixture.candidate()))
        #expect(fixture.days.map(\.status) == [.completed, .skipped, .planned])
    }
}
