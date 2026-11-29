import Testing
import Foundation
@testable import CapybaraTraining

/// `BlockLifecycle`: whether a block belongs to Planning (open) or History (closed) — the
/// tri-state `isClosed` override (nil = derive from completion) layered under `isArchived` — and,
/// within the open set, whether it's still in Planning or has become Active (`isPlanningFinished`,
/// issue #213).
@Suite("BlockLifecycle")
struct BlockLifecycleTests {

    private func candidate(
        isArchived: Bool = false, isClosed: Bool?, isCompleted: Bool, isPlanningFinished: Bool = true
    ) -> BlockLifecycle.Candidate {
        BlockLifecycle.Candidate(
            id: UUID(), isArchived: isArchived, isClosed: isClosed, isCompleted: isCompleted,
            isPlanningFinished: isPlanningFinished
        )
    }

    @Test("An open, unfinished block (nil override) is open, not closed")
    func sr_0ad51262_ak_cbv0_openUnfinishedIsOpen() {
        let candidate = candidate(isClosed: nil, isCompleted: false)
        #expect(BlockLifecycle.isOpen(candidate))
        #expect(!BlockLifecycle.isClosed(candidate))
    }

    @Test("A fully-completed block with no override auto-derives closed")
    func sr_0ad51262_ak_r7wv_fullyCompletedDerivesClosed() {
        let candidate = candidate(isClosed: nil, isCompleted: true)
        #expect(BlockLifecycle.isClosed(candidate))
        #expect(!BlockLifecycle.isOpen(candidate))
    }

    @Test("A manual Close pins an otherwise-incomplete block closed")
    func sr_0ad51262_ak_z520_manualClosePinsIncomplete() {
        let candidate = candidate(isClosed: true, isCompleted: false)
        #expect(BlockLifecycle.isClosed(candidate))
    }

    @Test("A manual Reopen keeps an otherwise-completed block open")
    func sr_0ad51262_ak_z520_manualReopenKeepsCompletedOpen() {
        let candidate = candidate(isClosed: false, isCompleted: true)
        #expect(BlockLifecycle.isOpen(candidate))
        #expect(!BlockLifecycle.isClosed(candidate))
    }

    @Test("An archived block is always closed, regardless of the override")
    func sr_0ad51262_ak_jt5r_archivedIsAlwaysClosed() {
        #expect(BlockLifecycle.isClosed(candidate(isArchived: true, isClosed: false, isCompleted: false)))
        #expect(BlockLifecycle.isClosed(candidate(isArchived: true, isClosed: nil, isCompleted: false)))
    }

    @Test("An empty/unstarted block (nil override, not completed) is open")
    func sr_0ad51262_ak_cbv0_emptyUnstartedIsOpen() {
        #expect(BlockLifecycle.isOpen(candidate(isClosed: nil, isCompleted: false)))
    }

    @Test("isOpen and isClosed are exact complements across the full state matrix")
    func sr_0ad51262_ak_cbv0_openAndClosedAreDisjoint() {
        for isArchived in [false, true] {
            for isClosed in [nil, false, true] as [Bool?] {
                for isCompleted in [false, true] {
                    let candidate = candidate(
                        isArchived: isArchived, isClosed: isClosed, isCompleted: isCompleted
                    )
                    #expect(BlockLifecycle.isOpen(candidate) != BlockLifecycle.isClosed(candidate))
                }
            }
        }
    }

    @Test("resolvedClosed: explicit override wins over completion")
    func sr_0ad51262_ak_z520_resolvedClosedOverrideWins() {
        #expect(BlockLifecycle.resolvedClosed(isClosed: true, isCompleted: false))
        #expect(!BlockLifecycle.resolvedClosed(isClosed: false, isCompleted: true))
    }

    @Test("resolvedClosed: nil override falls back to completion")
    func sr_0ad51262_ak_z520_resolvedClosedFallsBackToCompletion() {
        #expect(BlockLifecycle.resolvedClosed(isClosed: nil, isCompleted: true))
        #expect(!BlockLifecycle.resolvedClosed(isClosed: nil, isCompleted: false))
    }

    // MARK: - Planning / Active (issue #213)

    @Test("An open block still in planning is in Planning, not Active")
    func sr_597e237f_ak_ygg6_openUnfinishedPlanningIsInPlanning() {
        let candidate = candidate(isClosed: nil, isCompleted: false, isPlanningFinished: false)
        #expect(BlockLifecycle.isInPlanning(candidate))
        #expect(!BlockLifecycle.isActive(candidate))
    }

    @Test("An open block with planning finished is Active, not in Planning")
    func sr_597e237f_ak_ygg6_openFinishedPlanningIsActive() {
        let candidate = candidate(isClosed: nil, isCompleted: false, isPlanningFinished: true)
        #expect(BlockLifecycle.isActive(candidate))
        #expect(!BlockLifecycle.isInPlanning(candidate))
    }

    @Test("A closed block is neither in Planning nor Active, regardless of isPlanningFinished")
    func sr_0ad51262_ak_cbv0_closedIsNeitherPlanningNorActive() {
        for isPlanningFinished in [false, true] {
            let candidate = candidate(
                isClosed: true, isCompleted: false, isPlanningFinished: isPlanningFinished
            )
            #expect(!BlockLifecycle.isInPlanning(candidate))
            #expect(!BlockLifecycle.isActive(candidate))
        }
    }

    @Test("An archived block is neither in Planning nor Active, regardless of isPlanningFinished")
    func sr_0ad51262_ak_jt5r_archivedIsNeitherPlanningNorActive() {
        for isPlanningFinished in [false, true] {
            let candidate = candidate(
                isArchived: true, isClosed: nil, isCompleted: false,
                isPlanningFinished: isPlanningFinished
            )
            #expect(!BlockLifecycle.isInPlanning(candidate))
            #expect(!BlockLifecycle.isActive(candidate))
        }
    }

    @Test("isInPlanning/isActive partition the open set and are both false when closed, across the full matrix")
    func sr_597e237f_ak_ygg6_inPlanningAndActiveArePartitionOfOpen() {
        for isArchived in [false, true] {
            for isClosed in [nil, false, true] as [Bool?] {
                for isCompleted in [false, true] {
                    for isPlanningFinished in [false, true] {
                        let candidate = candidate(
                            isArchived: isArchived, isClosed: isClosed, isCompleted: isCompleted,
                            isPlanningFinished: isPlanningFinished
                        )
                        let inPlanning = BlockLifecycle.isInPlanning(candidate)
                        let active = BlockLifecycle.isActive(candidate)
                        if BlockLifecycle.isOpen(candidate) {
                            #expect(inPlanning != active)
                        } else {
                            #expect(!inPlanning && !active)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Close an Active block (issue #461)

    @Test("An Active block with no running session can be closed")
    func sr_6bc11910_ak_ng3y_closeAllowedWithoutSession() {
        let day = UUID()
        let result = BlockLifecycle.closeAvailability(
            candidate(isClosed: nil, isCompleted: false), blockDayIDs: [day], sessionDayIDs: [nil, nil]
        )
        #expect(result == .allowed)
    }

    @Test("A session of one of the block's days blocks closing, from either slot")
    func sr_6bc11910_ak_dsr8_closeBlockedByOwnSession() {
        let day = UUID()
        let active = candidate(isClosed: nil, isCompleted: false)
        #expect(BlockLifecycle.closeAvailability(active, blockDayIDs: [day], sessionDayIDs: [day, nil])
            == .sessionRunning)
        #expect(BlockLifecycle.closeAvailability(active, blockDayIDs: [day], sessionDayIDs: [nil, day])
            == .sessionRunning)
    }

    @Test("A session of another block's day does not block closing")
    func sr_6bc11910_ak_ng3y_closeAllowedWithForeignSession() {
        let result = BlockLifecycle.closeAvailability(
            candidate(isClosed: nil, isCompleted: false), blockDayIDs: [UUID()], sessionDayIDs: [UUID(), UUID()]
        )
        #expect(result == .allowed)
    }

    @Test("Close applies to drafts too (#515), but not to closed blocks")
    func sr_6bc11910_ak_f832_closeNotActive() {
        let draft = candidate(isClosed: nil, isCompleted: false, isPlanningFinished: false)
        #expect(BlockLifecycle.closeAvailability(draft, blockDayIDs: [], sessionDayIDs: []) == .allowed)
        let closed = candidate(isClosed: true, isCompleted: false)
        let completed = candidate(isClosed: nil, isCompleted: true)
        for item in [closed, completed] {
            #expect(BlockLifecycle.closeAvailability(item, blockDayIDs: [], sessionDayIDs: []) == .notActive)
        }
    }

    // MARK: - Draft by date (issue #515)

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600) ?? .gmt
        return calendar
    }()

    /// 2026-11-23 00:00 (+01:00) plus `day` days and `hour` hours.
    private static func date(_ day: Int, hour: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_795_388_400 + TimeInterval(day * 86_400 + hour * 3_600))
    }

    private func dated(firstDay: Date, isPlanningFinished: Bool = true) -> BlockLifecycle.Candidate {
        BlockLifecycle.Candidate(
            id: UUID(), isArchived: false, isClosed: nil, isCompleted: false,
            isPlanningFinished: isPlanningFinished, firstDay: firstDay
        )
    }

    @Test("A scheduled block whose first day lies ahead waits; from that day on it has started")
    func sr_597e237f_ak_bx3d_futureFirstDayIsDraft() {
        let block = dated(firstDay: Self.date(2, hour: 9))
        for today in [Self.date(0), Self.date(1, hour: 23)] {
            #expect(BlockLifecycle.isInPlanning(block, today: today, calendar: Self.calendar))
            #expect(!BlockLifecycle.isActive(block, today: today, calendar: Self.calendar))
        }
        // The first day counts by calendar day, not by the hour.
        for today in [Self.date(2), Self.date(2, hour: 23), Self.date(30)] {
            #expect(BlockLifecycle.isActive(block, today: today, calendar: Self.calendar))
            #expect(!BlockLifecycle.isInPlanning(block, today: today, calendar: Self.calendar))
        }
    }

    @Test("A draft stays a draft past its first day (#574)")
    func sr_597e237f_ak_gy49_draftStaysDraft() {
        let legacy = dated(firstDay: Self.date(-10), isPlanningFinished: false)
        #expect(BlockLifecycle.isInPlanning(legacy, today: Self.date(0), calendar: Self.calendar))
        #expect(BlockLifecycle.isDraft(legacy))
        #expect(!BlockLifecycle.isScheduled(legacy, today: Self.date(0), calendar: Self.calendar))
        // "Schedule block" writes `isPlanningFinished = true`.
        let started = dated(firstDay: Self.date(-10), isPlanningFinished: true)
        #expect(BlockLifecycle.isActive(started, today: Self.date(0), calendar: Self.calendar))
    }

    @Test("Draft, scheduled and started split the open blocks without overlap (#574)")
    func sr_597e237f_ak_ygg6_draftScheduledStartedDisjoint() {
        let today = Self.date(0)
        for isPlanningFinished in [false, true] {
            for firstDay in [Self.date(-3), today, Self.date(4)] {
                let block = dated(firstDay: firstDay, isPlanningFinished: isPlanningFinished)
                let states = [
                    BlockLifecycle.isDraft(block),
                    BlockLifecycle.isScheduled(block, today: today, calendar: Self.calendar),
                    BlockLifecycle.isActive(block, today: today, calendar: Self.calendar)
                ]
                #expect(states.count { $0 } == 1)
            }
        }
    }

    @Test("Schedule applies to drafts, back to draft only to untrained blocks still waiting (#574)")
    func sr_18c324ef_ak_hn2c_scheduleAndBackToDraftAvailability() {
        let today = Self.date(0)
        let draft = dated(firstDay: Self.date(3), isPlanningFinished: false)
        #expect(BlockLifecycle.canSchedule(draft))
        #expect(!BlockLifecycle.startsWhenScheduled(draft, today: today, calendar: Self.calendar))
        #expect(!BlockLifecycle.canReturnToDraft(draft, hasTrainingRecord: false, today: today, calendar: Self.calendar))

        // A draft whose first day has come starts on scheduling.
        let dueDraft = dated(firstDay: Self.date(0, hour: 9), isPlanningFinished: false)
        #expect(BlockLifecycle.startsWhenScheduled(dueDraft, today: today, calendar: Self.calendar))

        let scheduled = dated(firstDay: Self.date(3))
        #expect(!BlockLifecycle.canSchedule(scheduled))
        #expect(!BlockLifecycle.startsWhenScheduled(scheduled, today: today, calendar: Self.calendar))
        #expect(BlockLifecycle.canReturnToDraft(scheduled, hasTrainingRecord: false, today: today, calendar: Self.calendar))
        #expect(!BlockLifecycle.canReturnToDraft(scheduled, hasTrainingRecord: true, today: today, calendar: Self.calendar))

        let started = dated(firstDay: Self.date(-1))
        #expect(!BlockLifecycle.canReturnToDraft(started, hasTrainingRecord: false, today: today, calendar: Self.calendar))

        let closed = BlockLifecycle.Candidate(
            id: UUID(), isArchived: false, isClosed: true, isCompleted: false, isPlanningFinished: false
        )
        #expect(!BlockLifecycle.canSchedule(closed))
        #expect(!BlockLifecycle.canReturnToDraft(closed, hasTrainingRecord: false, today: today, calendar: Self.calendar))
    }

    @Test("A closed block is never a draft, even when its first day lies ahead")
    func sr_0ad51262_ak_cbv0_closedFutureBlockIsNoDraft() {
        let closed = BlockLifecycle.Candidate(
            id: UUID(), isArchived: false, isClosed: true, isCompleted: false, firstDay: Self.date(5)
        )
        #expect(!BlockLifecycle.isInPlanning(closed, today: Self.date(0), calendar: Self.calendar))
        #expect(!BlockLifecycle.isActive(closed, today: Self.date(0), calendar: Self.calendar))
    }
}
