import Foundation

/// Issue #897: the ride screen keeps the devices and the screen awake only while the ride really
/// runs. With the app in the background and the ride paused or not started for `grace`, the
/// devices go (the recording is in its file by then), so a ride left paused doesn't keep the
/// trainer taken and the app awake all night; coming back to the front connects them again. The
/// screen's automatic lock is off only while the stopwatch runs.
nonisolated public struct RideDeviceRest: Equatable, Sendable {
    /// How long a paused or not started ride keeps its devices in the background.
    public static let grace: TimeInterval = 5 * 60

    /// When the app went to the background (monotonic seconds); nil in the front.
    public private(set) var backgroundSince: TimeInterval?
    /// Since when the ride hasn't run; nil while it runs.
    public private(set) var idleSince: TimeInterval?

    public init() {}

    /// The screen may lock on its own unless the ride's stopwatch runs.
    public static func keepsScreenAwake(isRunning: Bool) -> Bool { isRunning }

    public mutating func enteredBackground(at now: TimeInterval) {
        if backgroundSince == nil { backgroundSince = now }
    }

    public mutating func becameActive() {
        backgroundSince = nil
    }

    /// Notes whether the ride runs at `now`; true once the devices should go: in the background,
    /// and neither the ride ran nor the app was in the front for `grace`.
    public mutating func devicesRest(isRunning: Bool, at now: TimeInterval) -> Bool {
        if isRunning {
            idleSince = nil
            return false
        }
        let idle = idleSince ?? now
        idleSince = idle
        guard let backgroundSince else { return false }
        return now - max(backgroundSince, idle) >= Self.grace
    }
}
