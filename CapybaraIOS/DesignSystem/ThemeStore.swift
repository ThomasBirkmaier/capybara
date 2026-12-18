import SwiftUI
import CapybaraDesignTokens

/// The athlete's color scheme (issue #954, Settings › Appearance). Two values, because a new
/// scheme builds the tabs anew and that must never happen under a running session:
/// `selected` is the athlete's pick, stored at once; `applied` is what the app draws with, and
/// follows `selected` only through `applySelection(isLocked:)` — when Settings closes and no
/// session or ride is open (`ThemeSwitchGate`).
///
/// A device setting in `UserDefaults.standard` (`ThemePreference.storageKey`), never in SwiftData
/// or the backup. DEBUG: `-appearanceTheme <raw>` starts in that scheme without storing it, for
/// screenshot tours.
@MainActor @Observable
final class ThemeStore {
    /// The scheme the athlete picked; checked in Appearance.
    private(set) var selected: AppearanceTheme
    /// The scheme the app draws with; `RootTabView` builds its tabs anew when it changes.
    private(set) var applied: AppearanceTheme

    @ObservationIgnored private let preference: ThemePreference

    init(defaults: UserDefaults = .standard, arguments: [String] = CommandLine.arguments) {
        preference = ThemePreference(storage: UserDefaultsThemeStorage(defaults: defaults))
        #if DEBUG
        let override = ThemePreference.launchOverride(in: arguments)
        #else
        let override: AppearanceTheme? = nil
        #endif
        let theme = override ?? preference.theme
        selected = theme
        applied = theme
        // Before any view resolves a color.
        ThemeRuntime.theme = theme
    }

    /// The athlete picks `theme` in Appearance: stored for the next launch at once, applied when
    /// Settings closes.
    func select(_ theme: AppearanceTheme) {
        guard theme != selected else { return }
        selected = theme
        preference.save(theme)
    }

    /// Applies the picked scheme unless `isLocked`; returns whether it changed. The resolver's
    /// copy changes first, so the tabs built for the new `applied` value draw in its colors.
    @discardableResult
    func applySelection(isLocked: Bool) -> Bool {
        guard let theme = ThemeSwitchGate.themeToApply(
            selected: selected, applied: applied, isLocked: isLocked
        ) else { return false }
        ThemeRuntime.theme = theme
        applied = theme
        themeChoiceDidChange(to: theme)
        return true
    }

    /// Runs each time a newly picked scheme is applied — never at launch or for the DEBUG
    /// argument — and lets the home-screen icon follow it (#959). Applying waits for Settings to
    /// close, so quick picks back and forth in Appearance end in one icon change.
    private func themeChoiceDidChange(to theme: AppearanceTheme) {
        AppIconSwitcher.apply(themeRawValue: theme.rawValue)
    }
}

/// `ThemePreference`'s storage in the app: the scheme's raw value in `UserDefaults`. Kept here,
/// not in the token library, so the widget extension linking that library declares no
/// `UserDefaults` use of its own.
nonisolated struct UserDefaultsThemeStorage: ThemeKeyValueStorage {
    let defaults: UserDefaults

    func string(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    func setString(_ value: String, forKey key: String) {
        defaults.set(value, forKey: key)
    }
}
