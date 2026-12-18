import Testing
import Foundation
@testable import CapybaraTraining

/// `RestTimer` and `RestDurationMemory` (issue #514) — pure value math over fixed dates.
@Suite("RestTimer")
struct RestTimerTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let exerciseID = UUID()

    private func timer(_ duration: TimeInterval = 90) -> RestTimer {
        RestTimer(dayID: UUID(), setID: UUID(), exerciseID: exerciseID, startedAt: start, duration: duration)
    }

    @Test("Counts down from the duration and finishes at its end")
    func sr_512f8a75_ak_r9ss_countsDown() {
        let rest = timer()
        #expect(rest.remaining(at: start) == 90)
        #expect(rest.remaining(at: start.addingTimeInterval(30)) == 60)
        #expect(!rest.isFinished(at: start.addingTimeInterval(89)))
        #expect(rest.isFinished(at: start.addingTimeInterval(90)))
        #expect(rest.remaining(at: start.addingTimeInterval(120)) == 0)
        #expect(rest.progress(at: start.addingTimeInterval(45)) == 0.5)
    }

    @Test("±15 s moves the end; it never ends before now or past the maximum")
    func sr_512f8a75_ak_bd4t_adjusts() {
        let rest = timer()
        let now = start.addingTimeInterval(80)
        #expect(rest.adjusted(by: 15, now: now).duration == 105)
        // 10 s left, −15 s: the rest ends right now.
        let shortened = rest.adjusted(by: -15, now: now)
        #expect(shortened.duration == 80)
        #expect(shortened.isFinished(at: now))
        #expect(timer(RestTimer.maximumDuration).adjusted(by: 15, now: start).duration == RestTimer.maximumDuration)
    }

    @Test("Skip ends the rest at the moment of the tap")
    func sr_512f8a75_ak_bd4t_skips() {
        let rest = timer().skipped(at: start.addingTimeInterval(20))
        #expect(rest.duration == 20)
        #expect(rest.isFinished(at: start.addingTimeInterval(20)))
    }

    @Test("Survives a round trip through its stored string")
    func sr_512f8a75_ak_ngg2_roundTrip() {
        let rest = timer(120)
        #expect(RestTimer.decode(rest.encoded()) == rest)
        #expect(RestTimer.decode("") == nil)
        #expect(RestTimer.decode("garbage") == nil)
    }

    @Test("Defaults: 3 min after a main lift, 90 s otherwise; a remembered rest wins")
    func sr_512f8a75_ak_y8jt_durations() {
        let memory = RestDurationMemory()
        #expect(memory.duration(for: exerciseID, kind: .mainLift) == 180)
        #expect(memory.duration(for: exerciseID, kind: .accessory) == 90)
        #expect(memory.duration(for: nil, kind: nil) == 90)

        let remembered = memory.remembering(135, for: exerciseID)
        #expect(remembered.duration(for: exerciseID, kind: .mainLift) == 135)
        #expect(remembered.duration(for: UUID(), kind: .mainLift) == 180)
        #expect(memory.remembering(135, for: nil) == memory)
        #expect(RestDurationMemory.decode(remembered.encoded()) == remembered)
        #expect(RestDurationMemory.decode("") == RestDurationMemory())
    }

    // MARK: - The tap 10 s before the end (design language §7)

    @Test("A running rest taps once when 10 s are left")
    func sr_fecb6c4d_ak_pqs4_tapsAtTenSecondsLeft() {
        let rest = timer(90)
        let cueAt = rest.finalStretchCue(at: start, cuedRest: nil)
        #expect(cueAt == start.addingTimeInterval(80))
        #expect(rest.finalStretchCue(at: start.addingTimeInterval(79), cuedRest: nil) == cueAt)
        // Once it has run past the moment, it is no longer ahead.
        #expect(rest.finalStretchCue(at: start.addingTimeInterval(80), cuedRest: nil) == nil)
    }

    @Test("+15 s before the tap moves it to 10 s before the new end")
    func sr_fecb6c4d_ak_g84v_lengthenedBeforeTheTap() {
        let now = start.addingTimeInterval(70)
        let longer = timer(90).adjusted(by: 15, now: now)
        #expect(longer.finalStretchCue(at: now, cuedRest: nil) == start.addingTimeInterval(95))
    }

    @Test("+15 s after the tap brings no second tap")
    func sr_fecb6c4d_ak_rsd9_noSecondTap() {
        let rest = timer(90)
        let tappedAt = start.addingTimeInterval(80)
        let longer = rest.adjusted(by: 15, now: start.addingTimeInterval(82))
        #expect(longer.identity == rest.identity)
        #expect(longer.finalStretchCue(at: start.addingTimeInterval(82), cuedRest: rest.identity) == nil)
        // Another rest (the next logged set) taps again.
        let next = RestTimer(dayID: UUID(), setID: UUID(), exerciseID: exerciseID, startedAt: tappedAt, duration: 90)
        #expect(next.finalStretchCue(at: tappedAt, cuedRest: rest.identity) == tappedAt.addingTimeInterval(80))
    }

    @Test("−15 s with 20 s left jumps past the moment: no tap")
    func sr_fecb6c4d_ak_t56w_shortenedPastIt() {
        let now = start.addingTimeInterval(70)
        let shorter = timer(90).adjusted(by: -15, now: now)
        #expect(shorter.remaining(at: now) == 5)
        #expect(shorter.finalStretchCue(at: now, cuedRest: nil) == nil)
    }

    @Test("A rest of 10 s, or one picked up with 5 s left, taps not at all")
    func sr_fecb6c4d_ak_gmkj_startsInsideTheLastStretch() {
        #expect(timer(10).finalStretchCue(at: start, cuedRest: nil) == nil)
        #expect(timer(8).finalStretchCue(at: start, cuedRest: nil) == nil)
        let relaunched = RestTimer.decode(timer(90).encoded())
        #expect(relaunched?.finalStretchCue(at: start.addingTimeInterval(85), cuedRest: nil) == nil)
    }
}
