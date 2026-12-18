import Foundation

/// What the ride's Live Activity shows on the Lock Screen and in the Dynamic Island (issue #962):
/// the running interval, its time left, its target and the power right now. Built by the app
/// (`RideActivityContent` in CapybaraTraining) and drawn by the widget extension, which links
/// only this library. Deliberately without heart rate (Thomas' decision): whoever holds the
/// locked phone shouldn't read it.
///
/// While the ride runs, the times are dates, so the system counts them down on its own
/// (`Text(timerInterval:)`) and the app only updates on an interval change or every few
/// seconds; while it is paused they are frozen seconds.
nonisolated public struct RideActivityStatus: Codable, Hashable, Sendable {
    /// The running interval's name; nil on a free ride and once the plan is done.
    public var intervalName: String?
    /// The running interval's number (from 1) and the plan's count; nil on a free ride.
    public var intervalNumber: Int?
    public var intervalCount: Int?
    /// When the running interval began and ends, while the ride runs.
    public var intervalStartedAt: Date?
    public var intervalEndsAt: Date?
    /// Whole seconds left in the interval, while the ride is paused.
    public var remainingWhilePaused: Int?
    /// The moment the ride's time would have been 0:00, while it runs: a free ride counts up
    /// from it.
    public var rideStartedAt: Date?
    /// The ride's whole seconds, while it is paused.
    public var elapsedWhilePaused: Int?
    public var isRunning: Bool
    /// Every planned interval has ended.
    public var isPlanDone: Bool
    /// The watts planned for the running interval (or a free ride's ERG watts).
    public var targetWatts: Int?
    /// The power the devices measure (3-second mean), in watts.
    public var powerWatts: Int?

    public init(
        intervalName: String? = nil, intervalNumber: Int? = nil, intervalCount: Int? = nil,
        intervalStartedAt: Date? = nil, intervalEndsAt: Date? = nil, remainingWhilePaused: Int? = nil,
        rideStartedAt: Date? = nil, elapsedWhilePaused: Int? = nil, isRunning: Bool,
        isPlanDone: Bool = false, targetWatts: Int? = nil, powerWatts: Int? = nil
    ) {
        self.intervalName = intervalName
        self.intervalNumber = intervalNumber
        self.intervalCount = intervalCount
        self.intervalStartedAt = intervalStartedAt
        self.intervalEndsAt = intervalEndsAt
        self.remainingWhilePaused = remainingWhilePaused
        self.rideStartedAt = rideStartedAt
        self.elapsedWhilePaused = elapsedWhilePaused
        self.isRunning = isRunning
        self.isPlanDone = isPlanDone
        self.targetWatts = targetWatts
        self.powerWatts = powerWatts
    }

    /// A free ride: no planned intervals.
    public var isFreeRide: Bool { intervalCount == nil }
}
