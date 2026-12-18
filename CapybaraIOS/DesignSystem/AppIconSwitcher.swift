import CapybaraTraining
import OSLog
import UIKit

/// Sets the home-screen icon of the chosen color scheme (#959). Call it only when the athlete
/// changes the scheme in Settings › Appearance, never at launch: iOS shows a notice each time an
/// icon is set. `AppIconChoice` decides, so the icon is only set when it really changes, and not
/// at all on a device without alternate icons or under the DEBUG launch argument
/// `-skipIconSwitch` (UI checks and screenshot tours, where the notice would cover the screen).
enum AppIconSwitcher {
    private static let log = Logger(subsystem: "com.thomasbirkmaier.capybara-ios", category: "app-icon")

    /// Shows the icon of the color scheme with this stored raw value (Lavender and any unknown
    /// value: the primary icon).
    @MainActor
    static func apply(themeRawValue: String) {
        let application = UIApplication.shared
        let decision = AppIconChoice.decision(
            themeRawValue: themeRawValue,
            // A request still on its way counts as the current icon, so two quick changes end
            // on the second one.
            currentIconName: requested ?? application.alternateIconName,
            supportsAlternateIcons: application.supportsAlternateIcons,
            isSkipped: isSkippedByLaunchArgument
        )
        guard case .set(let iconName) = decision else { return }
        requested = .some(iconName)
        Task {
            do {
                try await application.setAlternateIconName(iconName)
            } catch {
                log.error("Setting the app icon failed: \(error.localizedDescription, privacy: .public)")
                // The icon didn't change: forget the request, unless a later one replaced it, so
                // picking the scheme again retries instead of counting as already set.
                if requested == .some(iconName) { requested = nil }
            }
        }
    }

    /// The icon last asked for in this run; `nil` before the first request.
    @MainActor private static var requested: String??

    private static var isSkippedByLaunchArgument: Bool {
        #if DEBUG
        return CommandLine.arguments.contains("-skipIconSwitch")
        #else
        return false
        #endif
    }
}
