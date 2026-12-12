import Foundation
import OSLog
import UserNotifications
import CapybaraTraining

/// Issue #928: one quiet notification when a device's battery runs critically low
/// (`BatteryLog` decides when). It is passive — no sound, no lit screen during the ride — and
/// stays on the Lock Screen and in Notification Center, so it is still there after the ride.
/// One per device: a newer one replaces the older. Nothing leaves the phone.
enum DeviceBatteryAlerts {
    static let identifierPrefix = "device-battery-"
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "ride")

    static func isBatteryAlert(_ identifier: String) -> Bool {
        identifier.hasPrefix(identifierPrefix)
    }

    static func post(_ alert: BatteryAlert, device: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(device): battery low")
        content.body = String(localized: "\(alert.level) % left. Charge it before your next ride.")
        content.interruptionLevel = .passive
        content.threadIdentifier = "device-battery"
        let request = UNNotificationRequest(
            identifier: identifierPrefix + alert.deviceID.uuidString, content: content, trigger: nil
        )
        Task {
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                log.error("Battery notification not added: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Asks for permission to notify when a device is paired, unless it was decided already
    /// (the rest timer asks the same, with the same options).
    static func askOnce() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }
}
