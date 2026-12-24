import Foundation

/// The five color schemes the athlete picks from in Settings › Appearance (issue #954). Raw
/// values are stored (`ThemePreference.storageKey`), so keep the case names stable. Lavender is
/// the default and the scheme the app had before the choice existed.
nonisolated public enum AppearanceTheme: String, CaseIterable, Hashable, Sendable {
    /// Capybara's calm violet; ride in rose.
    case lavender
    /// Black and white, color only for data: strength blue, ride orange.
    case graphite
    /// Glacier blue; ride in pale sand (issue #1131).
    case fjord
    /// Lichen green; ride in clay (issue #1131).
    case moss
    /// Glowing orange; ride in pale slate blue (issue #1131).
    case ember

    /// The scheme a new install starts with, and the fallback for an unknown stored value.
    public static let defaultTheme = AppearanceTheme.lavender

    /// This scheme's roles in light or dark mode.
    public func palette(_ mode: ThemeMode) -> ThemePalette {
        ThemePalette.palette(for: self, mode: mode)
    }

    /// The colors this scheme shares with every other one: zones, heart rate, success, caution.
    /// The same for every scheme by design; asked through the scheme so callers never have to
    /// know that.
    public func fixedPalette(_ mode: ThemeMode) -> FixedPalette {
        FixedPalette.palette(for: mode)
    }
}

/// Light or dark: always the system's setting, the app has no switch of its own.
nonisolated public enum ThemeMode: String, CaseIterable, Hashable, Sendable {
    case light
    case dark
}
