import Foundation

/// The colors that are the same in every scheme (issue #954): the training zones, heart rate,
/// success and caution. Only light/dark changes them, so Z4 always looks like Z4.
nonisolated public struct FixedPalette: Hashable, Sendable {
    /// Z1 … Z7 of power and heart rate, index 0 = Z1.
    public let zones: [ThemeColor]
    /// The small heart beside a heart rate.
    public let heartRate: ThemeColor
    /// Done, gained, a record (as text and symbols).
    public let success: ThemeColor
    /// The wash behind a success tag (translucent).
    public let successTint: ThemeColor
    /// Success as the label of a tag on `successTint` (≥ 4.5:1 on it over every card and ground):
    /// a deeper green in light mode, `success` itself in dark mode.
    public let successText: ThemeColor
    /// Hints and warnings as text (≥ 4.5:1 on `surface`).
    public let caution: ThemeColor

    /// The highest zone number.
    public static let zoneCount = 7

    public init(
        zones: [ThemeColor], heartRate: ThemeColor, success: ThemeColor,
        successTint: ThemeColor, successText: ThemeColor, caution: ThemeColor
    ) {
        self.zones = zones
        self.heartRate = heartRate
        self.success = success
        self.successTint = successTint
        self.successText = successText
        self.caution = caution
    }

    /// Zone `number` (1 … 7); a number outside clamps to the nearest zone.
    public func zone(_ number: Int) -> ThemeColor {
        let index = min(max(number, 1), zones.count) - 1
        return zones[index]
    }

    public static func palette(for mode: ThemeMode) -> FixedPalette {
        switch mode {
        case .light: light
        case .dark: dark
        }
    }

    static let light = FixedPalette(
        zones: [
            ThemeColor(0x9097A0), ThemeColor(0x3B82F6), ThemeColor(0x1E9E66), ThemeColor(0xE0A800),
            ThemeColor(0xEF7520), ThemeColor(0xE5484D), ThemeColor(0x8B5CF6)
        ],
        heartRate: ThemeColor(0xE5484D),
        success: ThemeColor(0x16865A),
        successTint: ThemeColor(0x16865A, alpha: 0.11),
        successText: ThemeColor(0x0E6E49),
        caution: ThemeColor(0x8F5E00)
    )

    static let dark = FixedPalette(
        zones: [
            ThemeColor(0x8A9099), ThemeColor(0x5B9BFF), ThemeColor(0x3CC287), ThemeColor(0xF2C230),
            ThemeColor(0xFF8A3D), ThemeColor(0xFF6369), ThemeColor(0xA684FF)
        ],
        heartRate: ThemeColor(0xFF6369),
        success: ThemeColor(0x45C486),
        successTint: ThemeColor(0x45C486, alpha: 0.14),
        successText: ThemeColor(0x45C486),
        caution: ThemeColor(0xF2C230)
    )
}
