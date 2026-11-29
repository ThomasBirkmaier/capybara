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
}
