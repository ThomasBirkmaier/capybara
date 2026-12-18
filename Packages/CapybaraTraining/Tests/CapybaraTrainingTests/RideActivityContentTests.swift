import Foundation
import Testing
import CapybaraDesignTokens
@testable import CapybaraTraining

/// Issue #962: what the ride's Live Activity shows, when the app updates it, and which ones end
/// at launch.
struct RideActivityContentTests {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let dayID = UUID()

    /// Four intervals: 10 min warm-up, 5 min at 200 W, 3 min easy, 5 min at 220 W.
    private var segments: [RideSegment] {
        [
            RideSegment(name: "Warm-up", seconds: 600, mode: .erg, ergWatts: 140),
            RideSegment(name: "Threshold", seconds: 300, mode: .erg, ergWatts: 200),
            RideSegment(name: "Easy", seconds: 180, mode: .free),
            RideSegment(name: "Threshold", seconds: 300, mode: .erg, ergWatts: 220)
        ]
    }

    /// 30 s into the second interval.
    private var now: Date { start.addingTimeInterval(630) }

    private func status(
        clock: ActiveWorkoutState, segments: [RideSegment]? = nil, freeRide: FreeRide.Settings? = nil,
        power: Double? = 195.4, at moment: Date? = nil
    ) -> RideActivityStatus {
        RideActivityContent.status(
            segments: segments ?? self.segments, skips: [], freeRide: freeRide, clock: clock,
            powerWatts: power, now: moment ?? now
        )
    }

    @Test("A running interval shows its name, 2 of 4, its end, its target and the power")
    func sr_3c25b4_ak_hqnb_runningInterval() {
        let shown = status(clock: .running(dayId: dayID, startedAt: start))
        #expect(shown.intervalName == "Threshold")
        #expect(shown.intervalNumber == 2)
        #expect(shown.intervalCount == 4)
        #expect(shown.intervalEndsAt == now.addingTimeInterval(270))
        #expect(shown.intervalStartedAt == now.addingTimeInterval(-30))
        #expect(shown.targetWatts == 200)
        #expect(shown.powerWatts == 195)
        #expect(shown.isRunning)
        #expect(!shown.isPlanDone)
        #expect(shown.remainingWhilePaused == nil)
    }

    @Test("A paused ride shows the time left frozen")
    func sr_3c25b4_ak_tbn0_pausedRideIsFrozen() {
        let paused = ActiveWorkoutState.running(dayId: dayID, startedAt: start).paused(at: now)
        let shown = status(clock: paused, at: now.addingTimeInterval(120))
        #expect(shown.intervalNumber == 2)
        #expect(shown.remainingWhilePaused == 270)
        #expect(shown.elapsedWhilePaused == 630)
        #expect(shown.intervalEndsAt == nil)
        #expect(shown.rideStartedAt == nil)
        #expect(!shown.isRunning)
    }

    @Test("A free ride shows no interval, its time counting up and its ERG watts")
    func sr_3c25b4_ak_hbd1_freeRide() {
        let settings = FreeRide.Settings(start: FreeRide.Setting(mode: .erg, ergWatts: 180, resistancePercent: 30))
        let moment = start.addingTimeInterval(600)
        let shown = status(
            clock: .running(dayId: dayID, startedAt: start), segments: [], freeRide: settings, at: moment
        )
        #expect(shown.isFreeRide)
        #expect(shown.intervalName == nil)
        #expect(shown.intervalNumber == nil)
        #expect(shown.rideStartedAt == start)
        #expect(shown.targetWatts == 180)
        // In Free mode there are no watts set.
        let free = FreeRide.Settings(start: FreeRide.Setting(mode: .free, ergWatts: 180, resistancePercent: 30))
        let freeMode = status(clock: .running(dayId: dayID, startedAt: start), segments: [], freeRide: free)
        #expect(freeMode.targetWatts == nil)
    }

    @Test("A ride past its last interval shows the plan as done")
    func sr_3c25b4_ak_dzk9_planDone() {
        let shown = status(clock: .running(dayId: dayID, startedAt: start), at: start.addingTimeInterval(1_500))
        #expect(shown.isPlanDone)
        #expect(shown.intervalName == nil)
        #expect(shown.intervalEndsAt == nil)
        #expect(shown.targetWatts == nil)
    }

    @Test("The Live Activity's data holds no heart rate")
    func sr_3c25b4_ak_jpyw_noHeartRate() throws {
        let shown = status(clock: .running(dayId: dayID, startedAt: start))
        let data = try JSONEncoder().encode(shown)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(!object.keys.contains { $0.lowercased().contains("heart") || $0.lowercased().contains("bpm") })
        #expect(Set(object.keys).isSubset(of: [
            "intervalName", "intervalNumber", "intervalCount", "intervalStartedAt", "intervalEndsAt",
            "remainingWhilePaused", "rideStartedAt", "elapsedWhilePaused", "isRunning", "isPlanDone",
            "targetWatts", "powerWatts"
        ]))
    }

    @Test("A new interval goes out at once")
    func sr_c74b3e_ak_p8nd_newIntervalAtOnce() {
        let clock = ActiveWorkoutState.running(dayId: dayID, startedAt: start)
        let sentAt = start.addingTimeInterval(599)
        let sent = status(clock: clock, at: sentAt)
        let moment = start.addingTimeInterval(600)
        let next = status(clock: clock, at: moment)
        #expect(sent.intervalNumber == 1)
        #expect(next.intervalNumber == 2)
        #expect(RideActivityContent.shouldSend(next, after: sent, sentAt: sentAt, now: moment))
        // Pausing goes out at once too.
        let paused = status(clock: clock.paused(at: moment), at: moment)
        #expect(RideActivityContent.shouldSend(paused, after: sent, sentAt: sentAt, now: moment))
        // Nothing sent yet: always.
        #expect(RideActivityContent.shouldSend(next, after: nil, sentAt: nil, now: moment))
    }

    @Test("A new power value waits until 5 seconds have passed")
    func sr_c74b3e_ak_jdcr_powerWaitsFiveSeconds() {
        let clock = ActiveWorkoutState.running(dayId: dayID, startedAt: start)
        let sent = status(clock: clock, power: 190)
        let threeLater = now.addingTimeInterval(3)
        let changed = status(clock: clock, power: 230, at: threeLater)
        #expect(!RideActivityContent.shouldSend(changed, after: sent, sentAt: now, now: threeLater))
        let fiveLater = now.addingTimeInterval(5)
        let stillChanged = status(clock: clock, power: 230, at: fiveLater)
        #expect(RideActivityContent.shouldSend(stillChanged, after: sent, sentAt: now, now: fiveLater))
    }

    @Test("Nothing changed: nothing goes out")
    func sr_c74b3e_ak_h5rz_nothingChanged() {
        let clock = ActiveWorkoutState.running(dayId: dayID, startedAt: start)
        let sent = status(clock: clock)
        let later = now.addingTimeInterval(10)
        let same = status(clock: clock, at: later)
        #expect(!RideActivityContent.shouldSend(same, after: sent, sentAt: now, now: later))
    }

    @Test("A running ride is sent again after 60 seconds without a change; a paused one is not")
    func sr_c74b3e_ak_mr0v_keepAliveWhileRunning() {
        let clock = ActiveWorkoutState.running(dayId: dayID, startedAt: start)
        let sent = status(clock: clock)
        let minuteLater = now.addingTimeInterval(60)
        let same = status(clock: clock, at: minuteLater)
        #expect(!RideActivityContent.shouldSend(same, after: sent, sentAt: now, now: now.addingTimeInterval(59)))
        #expect(RideActivityContent.shouldSend(same, after: sent, sentAt: now, now: minuteLater))
        let paused = clock.paused(at: now)
        let pausedSent = status(clock: paused)
        let pausedSame = status(clock: paused, at: minuteLater)
        #expect(!RideActivityContent.shouldSend(pausedSame, after: pausedSent, sentAt: now, now: minuteLater))
    }

    @Test("A running interval's update goes out of date 10 s after the interval ends")
    func sr_f51877_ak_nf67_staleAfterTheInterval() {
        let shown = status(clock: .running(dayId: dayID, startedAt: start))
        #expect(RideActivityContent.staleDate(for: shown, now: now) == now.addingTimeInterval(280))
    }

    @Test("A free ride's update goes out of date 2:10 after it was sent")
    func sr_f51877_ak_dby5_freeRideStale() {
        let settings = FreeRide.Settings(start: FreeRide.Setting(mode: .erg, ergWatts: 180, resistancePercent: 30))
        let moment = start.addingTimeInterval(600)
        let shown = status(
            clock: .running(dayId: dayID, startedAt: start), segments: [], freeRide: settings, at: moment
        )
        #expect(RideActivityContent.staleDate(for: shown, now: moment) == moment.addingTimeInterval(130))
    }

    @Test("A paused ride's update never goes out of date")
    func sr_f51877_ak_htrm_pausedNeverStale() {
        let paused = ActiveWorkoutState.running(dayId: dayID, startedAt: start).paused(at: now)
        let shown = status(clock: paused, at: now.addingTimeInterval(120))
        #expect(RideActivityContent.staleDate(for: shown, now: now.addingTimeInterval(120)) == nil)
    }

    @Test("At launch, every ride Live Activity but the picked-up ride's ends")
    func sr_fa7482_ak_q6x0_launchKeepsPickedUpRide() {
        let rideA = UUID()
        let rideB = UUID()
        #expect(RideActivityContent.staleActivities([rideA, rideB], keeping: rideA) == [rideB])
    }

    @Test("At launch without a ride to pick up, every ride Live Activity ends")
    func sr_fa7482_ak_thty_launchWithoutRideEndsAll() {
        let rideA = UUID()
        let rideB = UUID()
        #expect(RideActivityContent.staleActivities([rideA, rideB], keeping: nil) == [rideA, rideB])
    }
}
