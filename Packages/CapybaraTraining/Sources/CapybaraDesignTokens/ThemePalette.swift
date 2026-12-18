import Foundation

/// Every color role of one scheme in one mode (issue #954, `docs/design/design-language.md`
/// "Color roles"). Values are the approved mockup's, as sRGB hex. Views never name a color; they
/// name a role, and the role resolves per scheme and light/dark. Only the five schemes below
/// exist, so the memberwise initializer stays internal.
nonisolated public struct ThemePalette: Hashable, Sendable {
    /// The screen's ground. Dark mode is pure black. Light mode is the mockup's hairline-depth
    /// ground: its base ground with 55 % of `raised` mixed in, a touch darker than white cards.
    public let background: ThemeColor
    /// Cards and grouped rows.
    public let surface: ThemeColor
    /// Tiles, chips and tracks that sit on a card.
    public let raised: ThemeColor
    /// Primary text and symbols.
    public let ink: ThemeColor
    /// Secondary text, units, captions (≥ 4.5:1 on `surface` and `background`).
    public let muted: ThemeColor
    /// Chevrons, placeholders, empty markers — never text that must be read.
    public let faint: ThemeColor
    /// Row separators inside a card (translucent).
    public let separator: ThemeColor
    /// The 0.5 pt edge of cards and round buttons (translucent).
    public let hairline: ThemeColor
    /// The one accent fill per screen.
    public let accent: ThemeColor
    /// Text and symbols on an `accent` fill.
    public let onAccent: ThemeColor
    /// Text, links and symbols in the accent hue on `surface`/`background` (≥ 4.5:1).
    public let accentText: ThemeColor
    /// The quiet accent wash behind the primary button and selected chips (translucent).
    public let tint: ThemeColor
    /// Data color of strength training: week marks, charts, block card.
    public let strength: ThemeColor
    /// Data color of rides; light/medium/hard are this color at 38/68/100 %.
    public let ride: ThemeColor

    /// The opacities of ride light/medium/hard in evaluations (issue #952).
    public static let rideIntensityOpacities: [Double] = [0.38, 0.68, 1]

    public static func palette(for theme: AppearanceTheme, mode: ThemeMode) -> ThemePalette {
        let pair: (light: ThemePalette, dark: ThemePalette) = switch theme {
        case .lavender: (lavenderLight, lavenderDark)
        case .graphite: (graphiteLight, graphiteDark)
        case .fjord: (fjordLight, fjordDark)
        case .moss: (mossLight, mossDark)
        case .ember: (emberLight, emberDark)
        }
        return mode == .dark ? pair.dark : pair.light
    }

    // MARK: - Shared values

    /// Dark grounds are pure black (OLED).
    private static let black = ThemeColor(0x000000)
    private static let white = ThemeColor(0xFFFFFF)
    /// Dark separators and card edges: white at 8–10 %.
    private static let darkHairline = ThemeColor(0xFFFFFF, alpha: 0.10)

    // MARK: - Lavender

    static let lavenderLight = ThemePalette(
        background: ThemeColor(0xF0EEF5), surface: white, raised: ThemeColor(0xECEAF2),
        ink: ThemeColor(0x16141E), muted: ThemeColor(0x6A6676), faint: ThemeColor(0xA9A6B4),
        separator: ThemeColor(0x16141E, alpha: 0.09), hairline: ThemeColor(0x16141E, alpha: 0.13),
        accent: ThemeColor(0x5B47E0), onAccent: white, accentText: ThemeColor(0x5240D6),
        tint: ThemeColor(0x5B47E0, alpha: 0.10),
        strength: ThemeColor(0x5B47E0), ride: ThemeColor(0xD2436E)
    )

    static let lavenderDark = ThemePalette(
        background: black, surface: ThemeColor(0x17161D), raised: ThemeColor(0x24232B),
        ink: ThemeColor(0xF3F2F7), muted: ThemeColor(0x9C99A8), faint: ThemeColor(0x5F5C69),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0x6F5CF2), onAccent: white, accentText: ThemeColor(0xAA9DFF),
        tint: ThemeColor(0x8F7DFF, alpha: 0.16),
        strength: ThemeColor(0x8F7DFF), ride: ThemeColor(0xFF6B93)
    )

    // MARK: - Graphite

    static let graphiteLight = ThemePalette(
        background: ThemeColor(0xEEEEEE), surface: white, raised: ThemeColor(0xEAEAEA),
        ink: ThemeColor(0x141414), muted: ThemeColor(0x6A6A6A), faint: ThemeColor(0xA8A8A8),
        separator: ThemeColor(0x000000, alpha: 0.09), hairline: ThemeColor(0x141414, alpha: 0.13),
        accent: ThemeColor(0x141414), onAccent: white, accentText: ThemeColor(0x141414),
        tint: ThemeColor(0x000000, alpha: 0.06),
        strength: ThemeColor(0x2F5BEA), ride: ThemeColor(0xEB6A1E)
    )

    static let graphiteDark = ThemePalette(
        background: black, surface: ThemeColor(0x171717), raised: ThemeColor(0x252525),
        ink: ThemeColor(0xF4F4F4), muted: ThemeColor(0x9B9B9B), faint: ThemeColor(0x5E5E5E),
        separator: ThemeColor(0xFFFFFF, alpha: 0.09), hairline: darkHairline,
        accent: ThemeColor(0xF4F4F4), onAccent: black, accentText: ThemeColor(0xF4F4F4),
        tint: ThemeColor(0xFFFFFF, alpha: 0.10),
        strength: ThemeColor(0x6A8DFF), ride: ThemeColor(0xFF8C42)
    )

    // MARK: - Fjord

    static let fjordLight = ThemePalette(
        background: ThemeColor(0xEAEFF0), surface: white, raised: ThemeColor(0xE5EBED),
        ink: ThemeColor(0x0F1A1D), muted: ThemeColor(0x5C6C72), faint: ThemeColor(0x9EACB1),
        separator: ThemeColor(0x0F1A1D, alpha: 0.09), hairline: ThemeColor(0x0F1A1D, alpha: 0.13),
        accent: ThemeColor(0x0A6A7B), onAccent: white, accentText: ThemeColor(0x0A6475),
        tint: ThemeColor(0x0A6A7B, alpha: 0.10),
        strength: ThemeColor(0x0A7C90), ride: ThemeColor(0xD98324)
    )

    static let fjordDark = ThemePalette(
        background: black, surface: ThemeColor(0x121A1C), raised: ThemeColor(0x1C2629),
        ink: ThemeColor(0xEDF4F5), muted: ThemeColor(0x8FA1A6), faint: ThemeColor(0x566569),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0x0E7E92), onAccent: white, accentText: ThemeColor(0x5CCBDD),
        tint: ThemeColor(0x4CC3D6, alpha: 0.15),
        strength: ThemeColor(0x45BCD0), ride: ThemeColor(0xF2A447)
    )

    // MARK: - Moss

    static let mossLight = ThemePalette(
        background: ThemeColor(0xECEEE8), surface: white, raised: ThemeColor(0xE8EAE3),
        ink: ThemeColor(0x141A13), muted: ThemeColor(0x636B5F), faint: ThemeColor(0xA3AA9F),
        separator: ThemeColor(0x141A13, alpha: 0.09), hairline: ThemeColor(0x141A13, alpha: 0.13),
        accent: ThemeColor(0x2C6A43), onAccent: white, accentText: ThemeColor(0x28623D),
        tint: ThemeColor(0x2C6A43, alpha: 0.10),
        strength: ThemeColor(0x2F7A4C), ride: ThemeColor(0xB9582F)
    )

    static let mossDark = ThemePalette(
        background: black, surface: ThemeColor(0x151915), raised: ThemeColor(0x20261F),
        ink: ThemeColor(0xF0F4EE), muted: ThemeColor(0x97A193), faint: ThemeColor(0x5A6357),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0x2F7A4C), onAccent: white, accentText: ThemeColor(0x7BD09A),
        tint: ThemeColor(0x7BD09A, alpha: 0.14),
        strength: ThemeColor(0x62C285), ride: ThemeColor(0xE8865A)
    )

    // MARK: - Ember

    static let emberLight = ThemePalette(
        background: ThemeColor(0xF2EDEA), surface: white, raised: ThemeColor(0xEEE8E4),
        ink: ThemeColor(0x1D1512), muted: ThemeColor(0x73655D), faint: ThemeColor(0xB0A39B),
        separator: ThemeColor(0x1D1512, alpha: 0.09), hairline: ThemeColor(0x1D1512, alpha: 0.13),
        accent: ThemeColor(0xC2410C), onAccent: white, accentText: ThemeColor(0xB03A0A),
        tint: ThemeColor(0xC2410C, alpha: 0.09),
        strength: ThemeColor(0xD0480F), ride: ThemeColor(0x2E63D6)
    )

    static let emberDark = ThemePalette(
        background: black, surface: ThemeColor(0x1A1513), raised: ThemeColor(0x27201C),
        ink: ThemeColor(0xF7F1EE), muted: ThemeColor(0xA8998F), faint: ThemeColor(0x64574F),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0xC9470F), onAccent: white, accentText: ThemeColor(0xFF8C57),
        tint: ThemeColor(0xFF8C57, alpha: 0.14),
        strength: ThemeColor(0xFF7A3D), ride: ThemeColor(0x6B97FF)
    )
}
