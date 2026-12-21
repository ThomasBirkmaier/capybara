import Testing
import Foundation
@testable import CapybaraTraining

/// The ring in a row of the earlier blocks (issue #997): how the block's sessions went.
@Suite("BlockOutcome")
struct BlockOutcomeTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// A date in December 2026.
    private func date(_ day: Int, hour: Int = 8) -> Date {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = day; components.hour = hour
        guard let date = calendar.date(from: components) else {
            Issue.record("invalid fixture date 2026-12-\(day)")
            return Date()
        }
        return date
    }

    private func strength(_ day: Int, _ status: TrainingDayStatus = .planned) -> BlockWeekStrip.Session {
        BlockWeekStrip.Session(date: date(day), kind: .strength, status: status)
    }

    private func ride(
        _ day: Int, _ status: TrainingDayStatus = .planned, abandoned: Bool = false
    ) -> BlockWeekStrip.Session {
        BlockWeekStrip.Session(date: date(day, hour: 17), kind: .ride, status: status, isAbandonedRide: abandoned)
    }

    @Test("Trained strength, trained rides, missed and skipped are each counted")
    func sr_a1d5c37651b7_ak_kbtb_sharesByCount() {
        let sessions = [
            strength(1, .completed), strength(3, .completed), strength(5, .completed),
            ride(2, .completed), ride(4, .completed),
            strength(8), strength(10, .skipped)
        ]
        let counts = BlockOutcome.counts(sessions: sessions, calendar: calendar)
        #expect(counts == BlockOutcome.Counts(strengthDone: 3, ridesDone: 2, missed: 1, skipped: 1, open: 0))
        #expect(counts.total == 7)
    }

    @Test("A block left open when the next one started keeps the days after its last session open")
    func sr_a1d5c37651b7_ak_zz34_supersededBlockKeepsDroppedDaysOpen() {
        let sessions = [strength(1, .completed), strength(3), strength(5, .completed), strength(8), ride(9)]
        let counts = BlockOutcome.counts(sessions: sessions, calendar: calendar)
        #expect(counts == BlockOutcome.Counts(strengthDone: 2, missed: 1, open: 2))
    }

    @Test("In a closed block, only planned sessions before its last trained or skipped day are missed")
    func sr_a1d5c37651b7_ak_w4c4_closedBlockCutsAtLastSession() {
        let sessions = [
            strength(1, .completed), strength(3), strength(5, .skipped),
            strength(5, .planned), strength(8), strength(10)
        ]
        let counts = BlockOutcome.counts(sessions: sessions, calendar: calendar)
        #expect(counts.missed == 1)
        #expect(counts.skipped == 1)
        #expect(counts.open == 3)

        let untouched = BlockOutcome.counts(
            sessions: [strength(1), strength(3)], calendar: calendar
        )
        #expect(untouched == BlockOutcome.Counts(open: 2))
    }

    @Test("A skipped session is not missed, and an abandoned ride counts nowhere")
    func sr_a1d5c37651b7_ak_g9s1_skippedAndAbandoned() {
        let sessions = [strength(1, .skipped), ride(2, abandoned: true), ride(3, .completed)]
        let counts = BlockOutcome.counts(sessions: sessions, calendar: calendar)
        #expect(counts == BlockOutcome.Counts(ridesDone: 1, skipped: 1))
    }
}

/// The marks on a block's page (issue #1034), the week strip's marks.
@Suite("BlockDayMark")
struct BlockDayMarkTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// A date in December 2026.
    private func date(_ day: Int, hour: Int = 8) -> Date {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = day; components.hour = hour
        guard let date = calendar.date(from: components) else {
            Issue.record("invalid fixture date 2026-12-\(day)")
            return Date()
        }
        return date
    }

    private func strength(_ day: Int, _ status: TrainingDayStatus = .planned) -> BlockWeekStrip.Session {
        BlockWeekStrip.Session(date: date(day), kind: .strength, status: status)
    }

    private func marks(
        _ sessions: [BlockWeekStrip.Session], hasEnded: Bool, today: Int
    ) -> [BlockDayMark] {
        let marks = BlockDayMark.marks(
            sessions: sessions, hasEnded: hasEnded, today: date(today, hour: 12), calendar: calendar
        )
        return sessions.map { marks[$0.id] ?? .planned }
    }

    @Test("Trained, skipped, planned and today's sessions get the week strip's marks")
    func sr_0922a0990527_ak_t0qr_marksByStatus() {
        let sessions = [strength(14, .completed), strength(16, .skipped), strength(22), strength(18)]
        #expect(marks(sessions, hasEnded: false, today: 18) == [.done, .skipped, .planned, .today])
    }

    @Test("In the running block, a planned session before today is missed")
    func sr_0922a0990527_ak_crzq_runningBlockMissesBeforeToday() {
        // Nothing trained since: the ring's rule would leave it open, Today calls it missed.
        let sessions = [strength(14, .completed), strength(16), strength(17), strength(20)]
        #expect(marks(sessions, hasEnded: false, today: 18) == [.done, .missed, .missed, .planned])
    }

    @Test("In an ended block, only planned sessions before its last trained or skipped day are missed")
    func sr_0922a0990527_ak_q5r7_endedBlockCutsAtLastSession() {
        let sessions = [
            strength(1, .completed), strength(3), strength(5, .skipped), strength(8), strength(10)
        ]
        #expect(marks(sessions, hasEnded: true, today: 18) == [.done, .missed, .skipped, .planned, .planned])
    }

    @Test("A ride that never got going is never missed")
    func sr_0922a0990527_ak_mgzf_abandonedRideNeverMissed() {
        let abandoned = BlockWeekStrip.Session(
            date: date(15, hour: 17), kind: .ride, status: .planned, isAbandonedRide: true
        )
        let running = [strength(14, .completed), abandoned, strength(16, .completed)]
        #expect(marks(running, hasEnded: false, today: 18) == [.done, .planned, .done])
        #expect(marks(running, hasEnded: true, today: 18) == [.done, .planned, .done])
    }
}
