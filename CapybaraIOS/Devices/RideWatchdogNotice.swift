import Foundation
import OSLog
import UIKit
import UserNotifications
import CapybaraTraining

/// Issue #1058: the one local notification that calls the rider back when the app is gone during
/// a ride (`RideWatchdog` decides when). The sensor hub moves it ahead on its ticks while the ride
/// records, so it only ever comes once the app stopped recording. Nothing leaves the phone.
@MainActor
final class RideWatchdogNotice {
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "ride")
    /// The due date of the request last added, nil while none is pending.
    private var pendingDue: Date?
    /// Drops the work of a request a newer change has replaced.
    private var generation = 0
    private var askedForPermission = false
    /// The request moves ahead at most this often; the hub ticks several times a second.
    private static let step: TimeInterval = 10

    /// From the sensor hub's tick: `clock` is its copy of the stopwatch, `dayID` the ride it
    /// records, `links` its devices. Moves the call-back ahead while the ride records, and takes
    /// it away otherwise (paused, ended, let go, no device).
    func refresh(clock: ActiveWorkoutState?, dayID: UUID?, links: [PairedSensors.Role: SensorHub.LinkState]) {
        let due = RideWatchdog.due(
            clock: clock, dayID: dayID, hasConnectedDevice: links.values.contains(.connected), recordedAt: Date()
        )
        // Issue #1112 (review CR14): a wall clock set back moves `due` before the pending one,
        // which must move too, or it fires while the ride records.
        if let due, let pendingDue, pendingDue != .distantFuture, abs(due.timeIntervalSince(pendingDue)) < Self.step {
            return
        }
        if due != nil, !askedForPermission {
            askedForPermission = true
            askOnce()
        }
        set(due: due)
    }

    /// Takes the call-back away: the ride was saved, thrown away or let go.
    func cancel() {
        set(due: nil)
    }

    /// Moves the call-back to `due`, or takes it away with nil.
    private func set(due: Date?) {
        guard due != pendingDue else { return }
        pendingDue = due
        generation += 1
        let scheduled = generation
        guard let due else {
            Self.removePending()
            return
        }
        let content = Self.content()
        Task {
            // A newer change since: it added or took away the request itself.
            guard generation == scheduled else { return }
            let request = UNNotificationRequest(
                identifier: RideWatchdog.identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(
                    timeInterval: max(1, due.timeIntervalSinceNow), repeats: false
                )
            )
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                Self.log.error("Ride call-back not added: \(error.localizedDescription, privacy: .public)")
            }
            // Taken away while this was being added: the take-away wins.
            if pendingDue == nil { Self.removePending() }
        }
    }

    private static func removePending() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [RideWatchdog.identifier])
    }

    /// At launch: what the app that was ended left delivered goes, and the pending call-back
    /// too unless `keepsPending`; the next save of a ride that runs on sets it again.
    func clearLeftOver(keepsPending: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [RideWatchdog.identifier])
        // Its due date is unknown here; any next change replaces or removes it.
        guard !keepsPending else {
            pendingDue = .distantFuture
            return
        }
        pendingDue = nil
        generation += 1
        Self.removePending()
    }

    /// The call-back at once, while the app is in the background: a ride iOS brought back that
    /// the rider didn't ride on (`RidePickUp`). Delivered, not pending, so the hub letting the
    /// devices go keeps it.
    func postIfInBackground() {
        guard UIApplication.shared.applicationState == .background else { return }
        let content = Self.content()
        Task {
            let request = UNNotificationRequest(identifier: RideWatchdog.identifier, content: content, trigger: nil)
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                Self.log.error("Ride call-back not posted: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func content() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your ride isn't being recorded")
        content.body = String(localized: "Open Capybara to ride on. Your ride so far is kept.")
        content.sound = .default
        // Like the end of a rest: a Focus shouldn't swallow it (issue #918's entitlement).
        content.interruptionLevel = .timeSensitive
        return content
    }

    /// Asks for permission to notify once, when a ride starts, unless it was decided already (the
    /// rest timer and the battery alerts ask the same, with the same options).
    private func askOnce() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }
}
