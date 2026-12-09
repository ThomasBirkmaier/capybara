import Foundation
import OSLog
import UserNotifications
import CapybaraTraining

/// Issue #840: local reminders two days and one day before the app's developer profile runs out
/// (`InstallExpiryReminders` works out when). Planned again at launch and on every return to the
/// foreground, so a renewed install moves them the next time the app opens. Review L11: no
/// background refresh for it any more, as the App Store build would declare a background mode it
/// never uses. Builds without an embedded profile (App Store, TestFlight) never run out this way
/// and get no reminder. Nothing leaves the phone.
enum InstallExpiryReminderScheduler {
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "install-expiry")

    /// The expiry the reminders were last planned for, to clear reminders shown for an older one.
    private static let plannedExpiryKey = "installExpiryRemindersPlannedFor"

    /// When the installed build's profile runs out, or `nil` without one.
    static var installExpiry: Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return InstallExpiryReminders.expirationDate(fromEmbeddedProfile: data)
    }

    /// The refresh in flight: launch and foreground can overlap, and each
    /// waits for the one before, so they never interleave their removing and adding.
    private static var inFlight: Task<Void, Never>?

    /// Replaces the pending reminders with the ones for the current install.
    static func refresh() async {
        let previous = inFlight
        let task = Task {
            await previous?.value
            await replaceReminders()
        }
        inFlight = task
        await task.value
    }

    /// Never asks for permission to notify: the rest timer asks when a rest first runs, and
    /// reminders added before that are delivered once it is given.
    private static func replaceReminders() async {
        let center = UNUserNotificationCenter.current()
        let identifiers = InstallExpiryReminders.identifiers
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        guard let expiresAt = installExpiry else {
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
            return
        }
        // A reminder already shown for an earlier install would now be wrong.
        let defaults = UserDefaults.standard
        if defaults.double(forKey: plannedExpiryKey) != expiresAt.timeIntervalSince1970 {
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
            defaults.set(expiresAt.timeIntervalSince1970, forKey: plannedExpiryKey)
        }

        let reminders = InstallExpiryReminders.plan(expiresAt: expiresAt, now: Date(), calendar: .current)
        for reminder in reminders {
            // An interval, not calendar components: those would float with a time zone change
            // and could fire after the install has run out.
            let interval = reminder.fireDate.timeIntervalSinceNow
            guard interval > 1 else { continue }
            let request = UNNotificationRequest(
                identifier: reminder.identifier, content: content(for: reminder),
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            )
            do {
                try await center.add(request)
            } catch {
                log.error("Install reminder not scheduled: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func content(for reminder: InstallExpiryReminders.Reminder) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let when = reminder.expiresAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        content.title = String(localized: "Capybara runs out soon")
        content.body = String(
            localized: "Stops opening on \(when). Unlock the iPhone near the Mac or reinstall from Xcode."
        )
        content.sound = .default
        return content
    }
}
