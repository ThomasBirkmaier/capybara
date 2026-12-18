import Foundation

/// The home-screen icon of each color scheme (#959). Lavender is the primary icon (`nil` for
/// `setAlternateIconName`); the other schemes have an alternate icon set of their own, named in
/// the app target's build setting `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` and drawn by
/// `scripts/app-icon/app_icon.py`. Keyed by the color scheme's stored raw value, so it doesn't
/// depend on the scheme type itself.
nonisolated public enum AppIconChoice {
    /// The alternate icon set of each scheme that isn't the primary one, by its raw value.
    public static let alternateIconNames: [String: String] = [
        "graphite": "AppIcon-Graphite",
        "fjord": "AppIcon-Fjord",
        "moss": "AppIcon-Moss",
        "ember": "AppIcon-Ember"
    ]

    /// The alternate icon name for a color scheme's raw value: `nil` (the primary Lavender icon)
    /// for Lavender and for any value the app doesn't know.
    public static func iconName(forThemeRawValue rawValue: String) -> String? {
        alternateIconNames[rawValue]
    }

    /// What applying a scheme does to the icon.
    nonisolated public enum Decision: Equatable, Sendable {
        /// Leave the icon as it is: it already matches, or the change is unavailable or skipped.
        case keep
        /// Set this alternate icon name (`nil` = the primary icon).
        case set(String?)
    }

    /// Whether to change the icon for `themeRawValue`. Only a real change sets it, because iOS
    /// shows the athlete a notice each time the icon is set.
    /// - Parameters:
    ///   - currentIconName: `alternateIconName` as the app reads it now (`nil` = primary).
    ///   - supportsAlternateIcons: whether the device can change app icons.
    ///   - isSkipped: a test launch asked not to change the icon.
    public static func decision(
        themeRawValue: String,
        currentIconName: String?,
        supportsAlternateIcons: Bool,
        isSkipped: Bool
    ) -> Decision {
        guard supportsAlternateIcons, !isSkipped else { return .keep }
        let wanted = iconName(forThemeRawValue: themeRawValue)
        return wanted == currentIconName ? .keep : .set(wanted)
    }
}
