import Foundation

/// Issue #840: an app installed from Xcode with a free developer profile stops opening once the
/// profile runs out (7 days). The Mac's auto-install script renews it in time, but only while the
/// Mac is awake and the iPhone unlocked, so the app itself reminds the athlete two days and one
/// day before. Pure: reading the profile's expiry and working out the reminder times; the app
/// shell hands the result to `UNUserNotificationCenter`.
nonisolated public enum InstallExpiryReminders {

    /// The local hour the reminders fire at: an evening, when the phone is near the Mac.
    public static let reminderHour = 19

    /// Days before the expiry day a reminder fires, each with its fixed place (notification
    /// identifier): planning again for a renewed install replaces the old reminders in place.
    public static let slots: [Slot] = [
        Slot(daysBefore: 2, identifier: "install-expiry-2d"),
        Slot(daysBefore: 1, identifier: "install-expiry-1d")
    ]

    public struct Slot: Equatable, Sendable {
        public let daysBefore: Int
        public let identifier: String
    }

    /// Every place a reminder can take, for removing all of them before planning again.
    public static var identifiers: [String] { slots.map(\.identifier) }

    public struct Reminder: Equatable, Sendable {
        /// The notification identifier: the same for the same slot, whatever the expiry.
        public let identifier: String
        public let daysBefore: Int
        public let fireDate: Date
        /// When the install runs out, for the reminder's text.
        public let expiresAt: Date
    }

    /// The reminders still ahead of `now`: at `reminderHour` local time two calendar days and
    /// one calendar day before the day the install runs out. A time that has passed, or any
    /// reminder for an install that has already run out, is left out.
    public static func plan(expiresAt: Date, now: Date, calendar: Calendar) -> [Reminder] {
        guard expiresAt > now else { return [] }
        let expiryDay = calendar.startOfDay(for: expiresAt)
        return slots.compactMap { slot in
            guard let day = calendar.date(byAdding: .day, value: -slot.daysBefore, to: expiryDay),
                  let fireDate = calendar.date(
                      bySettingHour: reminderHour, minute: 0, second: 0, of: day
                  ),
                  fireDate > now, fireDate < expiresAt
            else { return nil }
            return Reminder(
                identifier: slot.identifier, daysBefore: slot.daysBefore,
                fireDate: fireDate, expiresAt: expiresAt
            )
        }
    }

    /// The `ExpirationDate` of an embedded provisioning profile (`embedded.mobileprovision`).
    /// The file is a signed CMS envelope around a plain XML property list, so the list is cut
    /// out between its XML header and `</plist>` and parsed. `nil` for anything else.
    public static func expirationDate(fromEmbeddedProfile data: Data) -> Date? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.upperBound..<data.endIndex)
        else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let dictionary = plist as? [String: Any]
        else { return nil }
        return dictionary["ExpirationDate"] as? Date
    }
}
