import Foundation

/// Issue #1058: the call-back when the app is gone during a ride. While a ride runs with a
/// device connected, the sensor hub records it several times a second; its ticks move one local
/// notification `delay` ahead. As long as the app records, the notification never comes. Once
/// the app was ended (swiped away, crashed, ended by iOS) or stopped recording, the ticks stop
/// and it comes after at most `delay`: the rider learns it while still on the bike, and the
/// launch picks the ride up again (`RidePickUp`).
///
/// Only with a device connected: a ride by the clock alone has nothing keeping the app awake
/// once the screen locks, so its silence says nothing and a call-back would be a false alarm.
nonisolated public enum RideWatchdog {
    /// How long after the ride last recorded the call-back comes. Well above the spacing of the
    /// hub's ticks and of the request's moves (10 s), so a slow tick never sets it off.
    public static let delay: TimeInterval = 120
    /// The one notification's identifier; a newer request replaces the older.
    public static let identifier = "ride-watchdog"

    /// When the call-back is due after the ride recorded at `recordedAt`, or nil when none may be
    /// pending: `clock` (the hub's copy of the stopwatch) must be `dayID`'s and run, and a device
    /// must be connected.
    public static func due(
        clock: ActiveWorkoutState?, dayID: UUID?, hasConnectedDevice: Bool, recordedAt: Date
    ) -> Date? {
        guard let clock, let dayID, clock.dayId == dayID, clock.isRunning, hasConnectedDevice else { return nil }
        return recordedAt.addingTimeInterval(delay)
    }
}
