@preconcurrency import ActivityKit
import CapybaraDesignTokens
import CapybaraTraining
import Foundation
import OSLog

/// The ride's Live Activity (issue #962): the running interval, its time left, its target and
/// the power on the Lock Screen and in the Dynamic Island. Owned by the sensor hub, which shows
/// a status on its ticks while a ride screen holds the devices and ends the activity when the
/// last one lets go; nothing here writes the stopwatch slot or the ride state. What it shows and
/// when an update goes out are the package's (`RideActivityContent`). Nothing leaves the device:
/// no push, no network.
@MainActor
final class RideLiveActivityController {
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "ride")
    /// A refused start (the app was in the background, Live Activities are off) is tried again
    /// after this long, not on every tick.
    private static let retryAfter: TimeInterval = 60

    /// What went out last, when, and for which ride.
    private var sent: RideActivityStatus?
    private var sentAt: Date?
    private var sentDayID: UUID?
    /// When a start was last refused, and for which ride.
    private var refused: (dayID: UUID, at: Date)?
    /// The ride whose Live Activity the athlete swiped away: it isn't started again for that ride.
    private var dismissedDayID: UUID?
    /// Live Activity calls run one after another, so the last change is the one that sticks.
    private var queue: Task<Void, Never>?

    /// Shows `status` for `dayID`'s ride: starts its Live Activity if none runs, else updates it
    /// along `RideActivityContent.shouldSend`.
    /// Builds the ride's status at `now` and shows it (issue #962).
    func show( // swiftlint:disable:this function_parameter_count
        segments: [RideSegment], ride: ActiveRideState, clock: ActiveWorkoutState,
        powerWatts: Double?, dayID: UUID, now: Date
    ) {
        let status = RideActivityContent.status(
            segments: segments, skips: ride.skips, freeRide: ride.freeRide, clock: clock,
            powerWatts: powerWatts, now: now
        )
        show(status, dayID: dayID, now: now)
    }

    func show(_ status: RideActivityStatus, dayID: UUID, now: Date) {
        if sentDayID != dayID {
            sent = nil
            sentAt = nil
            sentDayID = dayID
        }
        guard dismissedDayID != dayID,
              RideActivityContent.shouldSend(status, after: sent, sentAt: sentAt, now: now)
        else { return }
        // Nothing shown yet and a start was refused a moment ago: wait out the back-off without
        // asking ActivityKit for its activities on every tick.
        if sent == nil, isBackingOff(dayID: dayID, now: now) { return }
        // Past its stale date (the app suspended or ended by iOS) the Live Activity shows "Open
        // Capybara" instead of a frozen time; running updates keep moving the date on.
        let content = ActivityContent(
            state: status, staleDate: RideActivityContent.staleDate(for: status, now: now)
        )
        if let activity = Self.liveActivity(for: dayID) {
            sent = status
            sentAt = now
            enqueue { await activity.update(content) }
            return
        }
        // One was shown for this ride and is gone: the athlete swiped it away.
        if sent != nil {
            dismissedDayID = dayID
            return
        }
        start(status, content: content, dayID: dayID, now: now)
    }

    /// Starts `dayID`'s Live Activity, unless a start was refused a moment ago.
    private func start(
        _ status: RideActivityStatus, content: ActivityContent<RideActivityStatus>, dayID: UUID, now: Date
    ) {
        if isBackingOff(dayID: dayID, now: now) { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            refused = (dayID, now)
            return
        }
        // One ride at a time: another ride's activity goes.
        for other in Activity<RideActivityAttributes>.activities {
            enqueue { await other.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            _ = try Activity<RideActivityAttributes>.request(
                attributes: RideActivityAttributes(dayID: dayID, themeRawValue: ThemeRuntime.theme.rawValue),
                content: content, pushType: nil
            )
            sent = status
            sentAt = now
            refused = nil
        } catch {
            refused = (dayID, now)
            Self.log.error("Ride Live Activity could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A start for `dayID` was refused less than `retryAfter` ago.
    private func isBackingOff(dayID: UUID, now: Date) -> Bool {
        guard let refused, refused.dayID == dayID else { return false }
        return now >= refused.at && now.timeIntervalSince(refused.at) < Self.retryAfter
    }

    /// The ride ended, was put away or let go of its devices: its Live Activity goes at once.
    /// Without `dayID`, every ride's goes.
    func end(dayID: UUID? = nil) {
        if dayID == nil || dayID == sentDayID {
            sent = nil
            sentAt = nil
            sentDayID = nil
        }
        refused = nil
        dismissedDayID = nil
        let activities = Activity<RideActivityAttributes>.activities
        for activity in activities where dayID == nil || activity.attributes.dayID == dayID {
            enqueue { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// At launch: ends every ride Live Activity but the one of the ride the launch picks up
    /// (`pickedUp`), so none is left from a ride iOS ended or one finished elsewhere.
    static func endStale(keeping pickedUp: UUID?) {
        let activities = Activity<RideActivityAttributes>.activities
        let stale = Set(RideActivityContent.staleActivities(activities.map(\.attributes.dayID), keeping: pickedUp))
        for activity in activities where stale.contains(activity.attributes.dayID) {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// The ride's activity still on screen and changeable.
    private static func liveActivity(for dayID: UUID) -> Activity<RideActivityAttributes>? {
        Activity<RideActivityAttributes>.activities.first {
            $0.attributes.dayID == dayID && ($0.activityState == .active || $0.activityState == .stale)
        }
    }

    private func enqueue(_ operation: @escaping () async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            await operation()
        }
    }
}
