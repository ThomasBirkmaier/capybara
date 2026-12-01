import BackgroundTasks
import Foundation
import OSLog
import UserNotifications
import CapybaraTraining

/// Issue #840: local reminders two days and one day before the app's developer profile runs out
/// (`InstallExpiryReminders` works out when). Planned again at launch, on every return to the
/// foreground and in a background refresh, because installing a renewed build doesn't launch the
/// app: the background refresh is what moves a renewed install's reminders without the athlete
/// opening the app (when iOS grants it). Builds without an embedded profile (App Store,
/// TestFlight) never run out this way and get no reminder. Nothing leaves the phone.
enum InstallExpiryReminderScheduler {
    /// Listed under `BGTaskSchedulerPermittedIdentifiers` in Info.plist as
    /// `$(PRODUCT_BUNDLE_IDENTIFIER).install-expiry`, so it follows a changed bundle identifier.
    static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "capybara") + ".install-expiry"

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

    /// The refresh in flight: launch, foreground and background refresh can overlap, and each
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
        scheduleBackgroundRefresh(before: reminders.map(\.fireDate))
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

    /// How long before a reminder the background refresh may run.
    private static let refreshLead: TimeInterval = 6 * 3600
    /// The shortest wait for the next refresh, so a refresh never asks to be woken again at once.
    private static let refreshGap: TimeInterval = 3600

    /// Asks iOS to wake the app a few hours before the next reminder, so a renewal installed
    /// since the last launch moves it first. iOS decides when (or whether) it actually runs.
    private static func scheduleBackgroundRefresh(before fireDates: [Date]) {
        let now = Date()
        guard let earliest = fireDates
            .map({ max($0.addingTimeInterval(-refreshLead), now.addingTimeInterval(refreshGap)) })
            .first(where: { candidate in fireDates.contains { $0 > candidate } })
        else { return }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = earliest
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.info("Install reminder refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }
}
