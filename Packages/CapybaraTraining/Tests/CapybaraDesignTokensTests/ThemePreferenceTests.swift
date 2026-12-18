import Foundation
import Testing
import CapybaraDesignTokens

/// Issue #954: the stored choice of scheme and when a picked scheme takes effect.
struct ThemePreferenceTests {

    /// An in-memory stand-in for `UserDefaults`.
    nonisolated private final class MemoryStorage: ThemeKeyValueStorage {
        var values: [String: String] = [:]

        func string(forKey key: String) -> String? { values[key] }

        func setString(_ value: String, forKey key: String) { values[key] = value }
    }

    /// The same adapter the app puts over `UserDefaults` (`UserDefaultsThemeStorage`).
    nonisolated private struct DefaultsStorage: ThemeKeyValueStorage {
        let defaults: UserDefaults

        func string(forKey key: String) -> String? { defaults.string(forKey: key) }

        func setString(_ value: String, forKey key: String) { defaults.set(value, forKey: key) }
    }

    @Test("Nothing stored reads as Lavender")
    func sr_c27fca_ak_zqqn_missingValueIsLavender() {
        let preference = ThemePreference(storage: MemoryStorage())
        #expect(preference.theme == .lavender)
    }

    @Test("An unknown stored name reads as Lavender")
    func sr_c27fca_ak_zqqn_unknownValueIsLavender() {
        let storage = MemoryStorage()
        storage.values[ThemePreference.storageKey] = "sunset"
        #expect(ThemePreference(storage: storage).theme == .lavender)
        #expect(ThemePreference.theme(fromRaw: "") == .lavender)
        #expect(ThemePreference.theme(fromRaw: "Fjord") == .lavender)
        #expect(ThemePreference.theme(fromRaw: nil) == .lavender)
    }

    @Test("A picked scheme is read back after a restart")
    func sr_c27fca_ak_gvcq_choiceSurvivesRestart() {
        let storage = MemoryStorage()
        ThemePreference(storage: storage).save(.fjord)
        // A new preference over the same storage is what the next launch builds.
        #expect(ThemePreference(storage: storage).theme == .fjord)
        #expect(storage.values["appearanceTheme"] == "fjord")
        for theme in AppearanceTheme.allCases {
            ThemePreference(storage: storage).save(theme)
            #expect(ThemePreference(storage: storage).theme == theme)
        }
    }

    @Test("The choice round-trips through UserDefaults")
    func sr_c27fca_ak_gvcq_userDefaultsRoundTrip() throws {
        let suite = "ThemePreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        ThemePreference(storage: DefaultsStorage(defaults: defaults)).save(.moss)
        #expect(defaults.string(forKey: ThemePreference.storageKey) == "moss")
        #expect(ThemePreference(storage: DefaultsStorage(defaults: defaults)).theme == .moss)
    }

    @Test("The screenshot tour's launch argument names a scheme")
    func sr_c27fca_ak_gvcq_launchOverride() {
        #expect(ThemePreference.launchOverride(in: ["app", "-appearanceTheme", "ember"]) == .ember)
        #expect(ThemePreference.launchOverride(in: ["app", "-appearanceTheme"]) == nil)
        #expect(ThemePreference.launchOverride(in: ["app", "-appearanceTheme", "neon"]) == nil)
        #expect(ThemePreference.launchOverride(in: ["app", "-seedDemoData"]) == nil)
    }

    @Test("An open session, ride, session screen or device hold locks the scheme")
    func sr_c27fca_ak_ffkk_openSessionLocksTheScheme() {
        #expect(!ThemeSwitchGate.isLocked(
            hasActiveWorkout: false, hasActiveRide: false, hasSessionScreen: false, holdsDevices: false
        ))
        #expect(ThemeSwitchGate.isLocked(
            hasActiveWorkout: true, hasActiveRide: false, hasSessionScreen: false, holdsDevices: false
        ))
        #expect(ThemeSwitchGate.isLocked(
            hasActiveWorkout: false, hasActiveRide: true, hasSessionScreen: false, holdsDevices: false
        ))
        #expect(ThemeSwitchGate.isLocked(
            hasActiveWorkout: false, hasActiveRide: false, hasSessionScreen: true, holdsDevices: false
        ))
        #expect(ThemeSwitchGate.isLocked(
            hasActiveWorkout: false, hasActiveRide: false, hasSessionScreen: false, holdsDevices: true
        ))
        // A locked switch never applies a picked scheme.
        #expect(ThemeSwitchGate.themeToApply(selected: .moss, applied: .lavender, isLocked: true) == nil)
    }

    @Test("Closing Settings applies a picked scheme, and only a new one")
    func sr_c27fca_ak_wphs_pickedSchemeAppliesWhenUnlocked() {
        #expect(ThemeSwitchGate.themeToApply(selected: .moss, applied: .lavender, isLocked: false) == .moss)
        #expect(ThemeSwitchGate.themeToApply(selected: .moss, applied: .moss, isLocked: false) == nil)
        #expect(ThemeSwitchGate.themeToApply(selected: .lavender, applied: .lavender, isLocked: true) == nil)
    }
}
