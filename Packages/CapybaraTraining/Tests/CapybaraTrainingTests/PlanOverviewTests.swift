import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `PlanOverview` (issues #515, #574): the one running block, and the Plan tab's scheduled blocks,
/// drafts and earlier blocks.
@Suite("PlanOverview")
struct PlanOverviewTests {

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// 2026-11-23 00:00 (+01:00) plus `day` days.
    private static func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400))
    }

    private static let today = date(0)

    private func entry(
        start: Int, created: Int = 0, isCompleted: Bool = false, isClosed: Bool? = nil,
        isPlanningFinished: Bool = true
    ) -> PlanOverview.Entry {
        PlanOverview.Entry(
            lifecycle: BlockLifecycle.Candidate(
                id: UUID(), isArchived: false, isClosed: isClosed, isCompleted: isCompleted,
                isPlanningFinished: isPlanningFinished, firstDay: Self.date(start)
            ),
            startDate: Self.date(start),
            createdAt: Self.date(created)
        )
    }

    private func sections(_ entries: [PlanOverview.Entry]) -> PlanOverview.Sections {
        PlanOverview.sections(of: entries, today: Self.today, calendar: Self.calendar)
    }

    @Test("No blocks: nothing runs, no drafts, nothing earlier")
    func sr_56b8bc64_ak_z6b0_empty() {
        #expect(sections([]) == PlanOverview.Sections(running: nil, scheduled: [], drafts: [], earlier: []))
    }

    @Test("Of two started blocks the later-started one runs; the other shows under earlier blocks")
    func sr_56b8bc64_ak_q43j_laterStartedRuns() {
        let older = entry(start: -40)
        let newer = entry(start: -3)
        let result = sections([older, newer])
        #expect(result.running == newer.id)
        #expect(result.earlier == [older.id])
        #expect(result.drafts.isEmpty)
    }

    @Test("An unfinished block runs before a completed (reopened) one that started later")
    func sr_56b8bc64_ak_zsw1_unfinishedBeatsCompleted() {
        let running = entry(start: -20)
        let reopenedDone = entry(start: -5, isCompleted: true, isClosed: false)
        let result = sections([running, reopenedDone])
        #expect(result.running == running.id)
        #expect(result.earlier == [reopenedDone.id])
    }

    @Test("When every started block is completed, the latest-started one still runs")
    func sr_56b8bc64_ak_zsw1_allCompletedLatestRuns() {
        let first = entry(start: -30, isCompleted: true, isClosed: false)
        let second = entry(start: -10, isCompleted: true, isClosed: false)
        #expect(sections([first, second]).running == second.id)
    }

    @Test("Same start date: the block created last runs")
    func sr_56b8bc64_ak_q43j_tieGoesToNewest() {
        let first = entry(start: 0, created: -2)
        let second = entry(start: 0, created: -1)
        #expect(sections([second, first]).running == second.id)
        #expect(sections([first, second]).running == second.id)
    }

    @Test("A scheduled block starting in the future waits, never the running block; next first")
    func sr_597e237f_ak_bx3d_futureBlocksAreScheduled() {
        let running = entry(start: -7)
        let later = entry(start: 21)
        let sooner = entry(start: 1)
        let result = sections([running, later, sooner])
        #expect(result.running == running.id)
        #expect(result.scheduled == [sooner.id, later.id])
        #expect(result.drafts.isEmpty)
        #expect(result.earlier.isEmpty)
    }

    @Test("A scheduled block whose first day has come runs, replacing the block before it")
    func sr_56b8bc64_ak_h8d7_scheduledStartsOnItsFirstDay() {
        let old = entry(start: -28)
        let next = entry(start: 0)
        let yesterday = PlanOverview.sections(of: [old, next], today: Self.date(-1), calendar: Self.calendar)
        #expect(yesterday.running == old.id)
        #expect(yesterday.scheduled == [next.id])

        let result = sections([old, next])
        #expect(result.running == next.id)
        #expect(result.earlier == [old.id])
        #expect(result.scheduled.isEmpty)
    }

    @Test("A legacy draft (planning never finished) stays a draft and never runs")
    func sr_597e237f_ak_gy49_legacyDraftNeverRuns() {
        let legacy = entry(start: -3, isPlanningFinished: false)
        let result = sections([legacy])
        #expect(result.running == nil)
        #expect(result.drafts == [legacy.id])
    }

    @Test("A draft never runs, whatever its dates, and lists apart from the scheduled blocks (#574)")
    func sr_597e237f_ak_gy49_draftsNeverRun() {
        let past = entry(start: -3, isPlanningFinished: false)
        let future = entry(start: 5, isPlanningFinished: false)
        let scheduled = entry(start: 2)
        let result = sections([future, scheduled, past])
        #expect(result.running == nil)
        #expect(result.drafts == [past.id, future.id])
        #expect(result.scheduled == [scheduled.id])
        #expect(result.earlier.isEmpty)
    }

    @Test("A draft next to the running block leaves it running (#574)")
    func sr_56b8bc64_ak_xgtr_draftBesideRunning() {
        let running = entry(start: -10)
        let draft = entry(start: -1, isPlanningFinished: false)
        let result = sections([running, draft])
        #expect(result.running == running.id)
        #expect(result.drafts == [draft.id])
        #expect(result.earlier.isEmpty)
    }

    @Test("Closed blocks list under earlier blocks, newest first, with superseded open ones")
    func sr_56b8bc64_ak_b6sg_earlierNewestFirst() {
        let closedOld = entry(start: -90, isClosed: true)
        let completed = entry(start: -60, isCompleted: true)
        let superseded = entry(start: -30)
        let running = entry(start: -2)
        let result = sections([closedOld, running, completed, superseded])
        #expect(result.running == running.id)
        #expect(result.earlier == [superseded.id, completed.id, closedOld.id])
    }

    @Test("With no block running, the scheduled block starting soonest is next; drafts never (#613)")
    func sr_ddd0ec67_ak_gd7y_nextScheduledSkipsDrafts() {
        let draft = entry(start: 1, isPlanningFinished: false)
        let later = entry(start: 20)
        let sooner = entry(start: 6)
        let closed = entry(start: 3, isClosed: true)
        let entries = [draft, later, closed, sooner]
        #expect(PlanOverview.runningID(in: entries, today: Self.today, calendar: Self.calendar) == nil)
        #expect(PlanOverview.nextScheduledID(in: entries, today: Self.today, calendar: Self.calendar) == sooner.id)
        #expect(PlanOverview.nextScheduledID(in: [draft], today: Self.today, calendar: Self.calendar) == nil)
    }

    @Test("A scheduled block is no longer next once its first day has come (#613)")
    func sr_ddd0ec67_ak_qwss_nextScheduledEndsOnFirstDay() {
        let next = entry(start: 2)
        #expect(PlanOverview.nextScheduledID(in: [next], today: Self.date(1), calendar: Self.calendar) == next.id)
        #expect(PlanOverview.nextScheduledID(in: [next], today: Self.date(2), calendar: Self.calendar) == nil)
        #expect(PlanOverview.runningID(in: [next], today: Self.date(2), calendar: Self.calendar) == next.id)
    }

    @Test("Days until a block starts count calendar days, whatever the time of day (#613)")
    func sr_ddd0ec67_ak_g3rv_daysUntilCountsCalendarDays() {
        let lateToday = Self.today.addingTimeInterval(23 * 3_600)
        let earlyIn6 = Self.date(6).addingTimeInterval(3_600)
        #expect(PlanOverview.daysUntil(earlyIn6, today: lateToday, calendar: Self.calendar) == 6)
        #expect(PlanOverview.daysUntil(Self.date(1), today: lateToday, calendar: Self.calendar) == 1)
        #expect(PlanOverview.daysUntil(Self.today, today: lateToday, calendar: Self.calendar) == 0)
    }

    @Test("Each block lands in exactly one group")
    func sr_56b8bc64_ak_b6sg_groupsAreDisjoint() {
        let entries = [
            entry(start: -50, isClosed: true), entry(start: -40), entry(start: -20, isCompleted: true),
            entry(start: -5), entry(start: -1, isPlanningFinished: false), entry(start: 3),
            entry(start: 10, isClosed: true)
        ]
        let result = sections(entries)
        let all = [result.running].compactMap { $0 } + result.scheduled + result.drafts + result.earlier
        #expect(all.count == entries.count)
        #expect(Set(all) == Set(entries.map(\.id)))
    }
}

/// `PlanOverview.runningBlock(in:profileID:)` and `RideTabStart.runningBlock(of:)` on real blocks.
@Suite("PlanOverview — integration")
@MainActor
struct PlanOverviewIntegrationTests {

    private func block(
        _ name: String, start: Date, profile: AthleteProfile?, context: ModelContext
    ) -> TrainingBlock {
        let block = TrainingBlock()
        block.name = name
        block.startDate = start
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        context.insert(cycle)
        let day = TrainingDay()
        day.date = start
        day.cycle = cycle
        context.insert(day)
        return block
    }

    @Test("Only the profile's own blocks count, and the free-rides container never runs")
    func sr_56b8bc64_ak_f3z8_profileAndContainer() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let mine = AthleteProfile(); context.insert(mine)
        let other = AthleteProfile(); context.insert(other)
        let now = Date()
        let own = block("Own", start: now.addingTimeInterval(-10 * 86_400), profile: mine, context: context)
        _ = block("Other", start: now.addingTimeInterval(-1 * 86_400), profile: other, context: context)
        let rides = block("Free rides", start: now.addingTimeInterval(-2 * 86_400), profile: mine, context: context)
        rides.holdsFreeRides = true
        rides.isClosed = false
        try context.save()

        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        #expect(PlanOverview.runningBlock(in: blocks, profileID: mine.id, today: now)?.id == own.id)
        #expect(PlanOverview.entries(of: blocks, profileID: mine.id).map(\.id) == [own.id])
        #expect(RideTabStart.runningBlock(of: mine, today: now)?.id == own.id)
    }

    @Test("The next scheduled block is found among real blocks, the profile's own only (#613)")
    func sr_ddd0ec67_ak_gd7y_nextScheduledBlockOnRealBlocks() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let mine = AthleteProfile(); context.insert(mine)
        let other = AthleteProfile(); context.insert(other)
        let now = Date()
        let next = block("Next", start: now.addingTimeInterval(5 * 86_400), profile: mine, context: context)
        _ = block("Other", start: now.addingTimeInterval(2 * 86_400), profile: other, context: context)
        try context.save()

        let blocks = try context.fetch(FetchDescriptor<TrainingBlock>())
        #expect(PlanOverview.runningBlock(in: blocks, profileID: mine.id, today: now) == nil)
        #expect(PlanOverview.nextScheduledBlock(in: blocks, profileID: mine.id, today: now)?.id == next.id)
    }

    @Test("The Ride tab and Today agree: a future block isn't the running block yet")
    func sr_56b8bc64_ak_nh3y_rideTabSkipsDraft() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let now = Date()
        let running = block("Now", start: now.addingTimeInterval(-3 * 86_400), profile: profile, context: context)
        _ = block("Next", start: now.addingTimeInterval(4 * 86_400), profile: profile, context: context)
        try context.save()

        #expect(RideTabStart.runningBlock(of: profile, today: now)?.id == running.id)
    }
}
