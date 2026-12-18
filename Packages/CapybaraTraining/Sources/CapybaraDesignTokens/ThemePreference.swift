import Foundation

/// Where the chosen scheme is kept: the app's `UserDefaults.standard`, a dictionary in tests.
/// The choice is a device setting — not training data, so neither SwiftData nor the backup.
/// The `UserDefaults` adapter lives in the app (`ThemeStore.swift`), so this library — which the
/// widget extension links too — never touches `UserDefaults` itself.
nonisolated public protocol ThemeKeyValueStorage {
    func string(forKey key: String) -> String?
    func setString(_ value: String, forKey key: String)
}

/// Reads and writes the athlete's color scheme (issue #954). An unknown or missing stored value
/// reads as the default, Lavender, so a scheme removed in a later version can't break the app.
nonisolated public struct ThemePreference {
    /// The `UserDefaults` key of the chosen scheme's raw value.
    public static let storageKey = "appearanceTheme"
    /// The DEBUG launch argument for screenshot tours: `-appearanceTheme fjord`.
    public static let launchArgument = "-appearanceTheme"

    private let storage: any ThemeKeyValueStorage

    public init(storage: any ThemeKeyValueStorage) {
        self.storage = storage
    }

    /// The stored scheme, or Lavender.
    public var theme: AppearanceTheme {
        Self.theme(fromRaw: storage.string(forKey: Self.storageKey))
    }

    /// Stores `theme` for the next launch.
    public func save(_ theme: AppearanceTheme) {
        storage.setString(theme.rawValue, forKey: Self.storageKey)
    }

    /// The scheme of a stored raw value; nil or unknown is the default.
    public static func theme(fromRaw raw: String?) -> AppearanceTheme {
        raw.flatMap(AppearanceTheme.init(rawValue:)) ?? AppearanceTheme.defaultTheme
    }

    /// The scheme a launch argument asks for (`-appearanceTheme <raw>`), if it names one.
    public static func launchOverride(in arguments: [String]) -> AppearanceTheme? {
        guard let index = arguments.firstIndex(of: launchArgument), index + 1 < arguments.count else {
            return nil
        }
        return AppearanceTheme(rawValue: arguments[index + 1])
    }
}
