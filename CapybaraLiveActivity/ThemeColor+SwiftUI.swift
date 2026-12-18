import CapybaraDesignTokens
import SwiftUI

// Issue #962: the extension draws with the athlete's scheme from the shared design tokens. The
// app resolves its colors through `ThemeRuntime`; the extension has no such state and resolves
// each palette from the scheme its data carries and the view's light/dark mode.

nonisolated extension ThemeColor {
    /// This token as a SwiftUI color.
    var color: Color {
        Color(.sRGB, red: redComponent, green: greenComponent, blue: blueComponent, opacity: alpha)
    }
}

nonisolated extension AppearanceTheme {
    /// The scheme a raw value names; nil or unknown is Lavender.
    static func from(raw: String?) -> AppearanceTheme {
        ThemePreference.theme(fromRaw: raw)
    }

    /// This scheme's palette in the view's light or dark mode.
    func palette(for scheme: ColorScheme) -> ThemePalette {
        palette(scheme == .dark ? .dark : .light)
    }
}

/// Times shown frozen (a paused ride): "4:30", or "1:02:05" from an hour on.
nonisolated enum ActivityTime {
    static func text(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let pattern: Duration.TimeFormatStyle.Pattern = clamped >= 3_600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(clamped).formatted(.time(pattern: pattern))
    }
}
