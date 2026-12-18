import Foundation
import CapybaraDesignTokens

/// The ride's Live Activity (issue #962): what it shows at a moment of the ride, and when the app
/// sends it an update. The sensor hub asks both on its ticks while a ride screen holds the
/// devices; it never writes the stopwatch slot for it.
nonisolated public enum RideActivityContent {
    /// The longest a changed power value waits before the Live Activity shows it. An interval
    /// change, a pause or a resume goes out at once.
    public static let refreshInterval: TimeInterval = 5
    /// The longest a running ride goes without an update, so its stale date stays ahead.
    public static let keepAliveInterval: TimeInterval = 60
    /// How long a free ride's update counts as current (the next keep-alive comes well before).
    public static let freeRideFreshFor: TimeInterval = 120
    /// The leeway past the moment an update stops being right before the Live Activity shows
    /// itself as out of date.
    public static let staleGrace: TimeInterval = 10

    /// The status of a ride at `now`.
    /// - Parameters:
    ///   - segments: the planned intervals; empty on a free ride.
    ///   - skips: the ride's skips (`ActiveRideState.skips`).
    ///   - freeRide: a free ride's settings, nil on a planned ride.
    ///   - clock: the ride's stopwatch, already paused at the plan's end if it ended
    ///     (`RidePlanEnd`).
    ///   - powerWatts: the measured power right now, nil without a fresh value.
    public static func status( // swiftlint:disable:this function_parameter_count
        segments: [RideSegment], skips: [TimeInterval], freeRide: FreeRide.Settings?,
        clock: ActiveWorkoutState, powerWatts: Double?, now: Date
    ) -> RideActivityStatus {
        let elapsed = max(0, clock.elapsed(at: now))
        let isRunning = clock.isRunning
        let power = powerWatts.flatMap { $0.isFinite ? max(0, Int(clampingRounded: $0)) : nil }
        var status = RideActivityStatus(
            rideStartedAt: isRunning ? now.addingTimeInterval(-elapsed) : nil,
            elapsedWhilePaused: isRunning ? nil : Int(elapsed.rounded(.down)),
            isRunning: isRunning,
            powerWatts: power
        )
        guard freeRide == nil, !segments.isEmpty else {
            status.targetWatts = freeRide?.ergTarget
            return status
        }
        let position = RideTimeline.position(planned: segments.map(\.seconds), skips: skips, at: elapsed)
        status.intervalCount = segments.count
        guard !position.isFinished else {
            status.isPlanDone = true
            status.intervalNumber = segments.count
            return status
        }
        let segment = segments[position.index]
        status.intervalName = segment.name
        status.intervalNumber = position.index + 1
        status.targetWatts = segment.ergTarget
        if isRunning {
            status.intervalStartedAt = now.addingTimeInterval(-position.intoSegment)
            status.intervalEndsAt = now.addingTimeInterval(position.remaining)
        } else {
            status.remainingWhilePaused = Int(position.remaining.rounded(.up))
        }
        return status
    }

    /// When an update sent at `now` stops being right, so the Live Activity shows "Open Capybara"
    /// instead of a frozen time if the app can no longer update it (suspended, ended by iOS):
    /// `staleGrace` after the running interval's end, or `freeRideFreshFor` plus the grace after
    /// `now` on a free ride (and a running ride past its plan). A paused ride shows frozen times
    /// that stay right, so it has none.
    public static func staleDate(for status: RideActivityStatus, now: Date) -> Date? {
        guard status.isRunning else { return nil }
        if let end = status.intervalEndsAt {
            return end.addingTimeInterval(staleGrace)
        }
        return now.addingTimeInterval(freeRideFreshFor + staleGrace)
    }

    /// Whether `status` should go to the Live Activity now, after `sent` went out at `sentAt`:
    /// at once when the interval, its target, the run state or the plan's end changed, or its
    /// times moved by a second or more (a skip, a corrected clock); a new power value or a
    /// paused second only once `refreshInterval` has passed; while the ride runs, at least every
    /// `keepAliveInterval`, so its stale date moves on. Always when nothing was sent yet.
    public static func shouldSend(
        _ status: RideActivityStatus, after sent: RideActivityStatus?, sentAt: Date?, now: Date
    ) -> Bool {
        guard let sent, let sentAt else { return true }
        let changedShape = status.intervalNumber != sent.intervalNumber
            || status.intervalCount != sent.intervalCount
            || status.intervalName != sent.intervalName
            || status.isRunning != sent.isRunning
            || status.isPlanDone != sent.isPlanDone
            || status.targetWatts != sent.targetWatts
            || moved(status.intervalEndsAt, sent.intervalEndsAt)
            || moved(status.rideStartedAt, sent.rideStartedAt)
        if changedShape { return true }
        let waited = now.timeIntervalSince(sentAt)
        if status.isRunning, waited >= keepAliveInterval { return true }
        let changedValues = status.powerWatts != sent.powerWatts
            || status.remainingWhilePaused != sent.remainingWhilePaused
            || status.elapsedWhilePaused != sent.elapsedWhilePaused
        guard changedValues else { return false }
        // A clock set back counts as time passed, so the update isn't held for long.
        return waited >= refreshInterval || now < sentAt
    }

    /// The rides among `dayIDs` (one per running Live Activity) whose Live Activity ends at
    /// launch: every one but the ride the launch picks up (`kept`), so none is left from a ride
    /// that iOS ended or that was finished elsewhere.
    public static func staleActivities(_ dayIDs: [UUID], keeping kept: UUID?) -> [UUID] {
        dayIDs.filter { $0 != kept }
    }

    private static func moved(_ new: Date?, _ old: Date?) -> Bool {
        switch (new, old) {
        case (nil, nil): false
        case let (new?, old?): abs(new.timeIntervalSince(old)) >= 1
        default: true
        }
    }
}
