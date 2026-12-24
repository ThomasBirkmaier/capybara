import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #1058: when the call-back for a ride the app stopped recording is due.
@Suite("RideWatchdog")
struct RideWatchdogTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let day = UUID()

    private static func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private static var running: ActiveWorkoutState { .running(dayId: day, startedAt: start) }

    @Test("A running ride with a device connected has its call-back due 120 s after it last recorded")
    func sr_6e50a32d_ak_v82s_dueAfterEachSave() {
        let first = RideWatchdog.due(
            clock: Self.running, dayID: Self.day, hasConnectedDevice: true, recordedAt: Self.after(10)
        )
        #expect(first == Self.after(130))
        // Recording on moves it ahead, so it never comes while the ride records.
        let next = RideWatchdog.due(
            clock: Self.running, dayID: Self.day, hasConnectedDevice: true, recordedAt: Self.after(20)
        )
        #expect(next == Self.after(140))
        #expect(RideWatchdog.delay == 120)
        // Far above the 10 s the request moves at most.
        #expect(RideWatchdog.delay >= 10 * 10)
    }

    @Test("No call-back is due for a paused or ended ride, another day's stopwatch, or without a device")
    func sr_6e50a32d_ak_b7fh_noneWithoutARunningConnectedRide() {
        let saved = Self.after(300)
        let paused = Self.running.paused(at: Self.after(200), byHand: true)
        #expect(RideWatchdog.due(clock: paused, dayID: Self.day, hasConnectedDevice: true, recordedAt: saved) == nil)
        // Ended: the hub's copy of the stopwatch is gone.
        #expect(RideWatchdog.due(clock: nil, dayID: Self.day, hasConnectedDevice: true, recordedAt: saved) == nil)
        // The recorder of no ride, or of another day than the stopwatch's.
        #expect(RideWatchdog.due(clock: Self.running, dayID: nil, hasConnectedDevice: true, recordedAt: saved) == nil)
        #expect(RideWatchdog.due(clock: Self.running, dayID: UUID(), hasConnectedDevice: true, recordedAt: saved) == nil)
        // A ride by the clock alone: the app may sleep with the screen locked, a call-back would lie.
        #expect(RideWatchdog.due(clock: Self.running, dayID: Self.day, hasConnectedDevice: false, recordedAt: saved) == nil)
    }
}
