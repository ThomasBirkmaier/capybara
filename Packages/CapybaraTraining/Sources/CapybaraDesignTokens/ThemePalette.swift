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
    /// The tint of a system control that iOS draws white on: a toggle's track, a date picker's
    /// chosen day. `accentText` where the accent carries white text; where it carries dark text, a
    /// deeper color of the scheme that white reads on (issue #1131). Never a text color.
    public let controlTint: ThemeColor

    /// The app's tint (`.tint`): what iOS writes and draws with it on the ground and on cards, such
    /// as toolbar buttons, links, a menu's value and the chosen tab. `accentText`, except where
    /// `controlTint` reads as text too: Graphite dark's accent text is white, so its links stay blue.
    public var systemTint: ThemeColor {
        ContrastRatio.of(controlTint, on: raised) >= ContrastRatio.minimumForText ? controlTint : accentText
    }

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

    /// The palette with iOS's Increase Contrast on: chevrons, placeholders and quiet marks take
    /// the secondary text color, and separators and card edges are twice as strong. Everything
    /// else already reaches WCAG AA and stays as it is, so the scheme keeps its look.
    public func increasedContrast() -> ThemePalette {
        ThemePalette(
            background: background, surface: surface, raised: raised, ink: ink, muted: muted,
            faint: muted,
            separator: separator.opacity(min(1, separator.alpha * 2)),
            hairline: hairline.opacity(min(1, hairline.alpha * 2)),
            accent: accent, onAccent: onAccent, accentText: accentText, tint: tint,
            strength: strength, ride: ride, controlTint: controlTint
        )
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
        strength: ThemeColor(0x5B47E0), ride: ThemeColor(0xD2436E),
        controlTint: ThemeColor(0x5240D6)
    )

    static let lavenderDark = ThemePalette(
        background: black, surface: ThemeColor(0x17161D), raised: ThemeColor(0x24232B),
        ink: ThemeColor(0xF3F2F7), muted: ThemeColor(0x9C99A8), faint: ThemeColor(0x5F5C69),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0x6F5CF2), onAccent: white, accentText: ThemeColor(0xAA9DFF),
        tint: ThemeColor(0x8F7DFF, alpha: 0.16),
        strength: ThemeColor(0x8F7DFF), ride: ThemeColor(0xFF6B93),
        controlTint: ThemeColor(0xAA9DFF)
    )

    // MARK: - Graphite

    static let graphiteLight = ThemePalette(
        background: ThemeColor(0xEEEEEE), surface: white, raised: ThemeColor(0xEAEAEA),
        ink: ThemeColor(0x141414), muted: ThemeColor(0x686868), faint: ThemeColor(0xA8A8A8),
        separator: ThemeColor(0x000000, alpha: 0.09), hairline: ThemeColor(0x141414, alpha: 0.13),
        accent: ThemeColor(0x141414), onAccent: white, accentText: ThemeColor(0x141414),
        tint: ThemeColor(0x000000, alpha: 0.06),
        strength: ThemeColor(0x2F5BEA), ride: ThemeColor(0xEB6A1E),
        controlTint: ThemeColor(0x141414)
    )

    static let graphiteDark = ThemePalette(
        background: black, surface: ThemeColor(0x171717), raised: ThemeColor(0x252525),
        ink: ThemeColor(0xF4F4F4), muted: ThemeColor(0x9B9B9B), faint: ThemeColor(0x5E5E5E),
        separator: ThemeColor(0xFFFFFF, alpha: 0.09), hairline: darkHairline,
        accent: ThemeColor(0xF4F4F4), onAccent: black, accentText: ThemeColor(0xF4F4F4),
        tint: ThemeColor(0xFFFFFF, alpha: 0.10),
        strength: ThemeColor(0x6A8DFF), ride: ThemeColor(0xFF8C42),
        controlTint: ThemeColor(0x6A8DFF)
    )

    // MARK: - Fjord

    // Issue #1131: a glacier accent that carries dark text in dark mode, strength in the same
    // glacier hue and ride in pale sand, so the scheme reads as one coast rather than two camps.
    static let fjordLight = ThemePalette(
        background: ThemeColor(0xE2EEF0), surface: white, raised: ThemeColor(0xDCE9EC),
        ink: ThemeColor(0x0B1A1E), muted: ThemeColor(0x566A71), faint: ThemeColor(0x98AEB4),
        separator: ThemeColor(0x0B1A1E, alpha: 0.09), hairline: ThemeColor(0x0B1A1E, alpha: 0.13),
        accent: ThemeColor(0x0A7C90), onAccent: white, accentText: ThemeColor(0x08687A),
        tint: ThemeColor(0x0A7C90, alpha: 0.10),
        strength: ThemeColor(0x0A7C90), ride: ThemeColor(0xA8701E),
        controlTint: ThemeColor(0x08687A)
    )

    static let fjordDark = ThemePalette(
        background: black, surface: ThemeColor(0x0D1B1F), raised: ThemeColor(0x152A2F),
        ink: ThemeColor(0xEAF6F8), muted: ThemeColor(0x8DA7AE), faint: ThemeColor(0x4F6A71),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0x19B3CC), onAccent: ThemeColor(0x00161B), accentText: ThemeColor(0x6FDDEE),
        tint: ThemeColor(0x6FDDEE, alpha: 0.15),
        strength: ThemeColor(0x6FDDEE), ride: ThemeColor(0xF2CF8E),
        controlTint: ThemeColor(0x0A7C90)
    )

    // MARK: - Moss

    // Issue #1131: lichen green instead of a muddy forest green, apart from success and zone 3,
    // with clay for rides.
    static let mossLight = ThemePalette(
        background: ThemeColor(0xE8EDDF), surface: white, raised: ThemeColor(0xE2E8D8),
        ink: ThemeColor(0x121A0E), muted: ThemeColor(0x5A6652), faint: ThemeColor(0xA0AA97),
        separator: ThemeColor(0x121A0E, alpha: 0.09), hairline: ThemeColor(0x121A0E, alpha: 0.13),
        accent: ThemeColor(0x3E6B1F), onAccent: white, accentText: ThemeColor(0x3A6418),
        tint: ThemeColor(0x3E6B1F, alpha: 0.10),
        strength: ThemeColor(0x4C7F22), ride: ThemeColor(0xA8572F),
        controlTint: ThemeColor(0x3A6418)
    )

    static let mossDark = ThemePalette(
        background: black, surface: ThemeColor(0x111A12), raised: ThemeColor(0x1B281C),
        ink: ThemeColor(0xEFF5EA), muted: ThemeColor(0x97A58F), faint: ThemeColor(0x58654F),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0xA8E05F), onAccent: ThemeColor(0x0E1A06), accentText: ThemeColor(0xB9EA77),
        tint: ThemeColor(0xB9EA77, alpha: 0.14),
        strength: ThemeColor(0xB9EA77), ride: ThemeColor(0xE8A27C),
        controlTint: ThemeColor(0x3E6B1F)
    )

    // MARK: - Ember

    // Issue #1131: a glowing orange that carries dark text in dark mode, and a pale slate blue
    // for rides instead of zone 2's blue.
    static let emberLight = ThemePalette(
        background: ThemeColor(0xF5EBE3), surface: white, raised: ThemeColor(0xF0E4DB),
        ink: ThemeColor(0x1F1410), muted: ThemeColor(0x706058), faint: ThemeColor(0xB3A396),
        separator: ThemeColor(0x1F1410, alpha: 0.09), hairline: ThemeColor(0x1F1410, alpha: 0.13),
        accent: ThemeColor(0xC2410C), onAccent: white, accentText: ThemeColor(0xB23C0A),
        tint: ThemeColor(0xC2410C, alpha: 0.09),
        strength: ThemeColor(0xD0480F), ride: ThemeColor(0x55699A),
        controlTint: ThemeColor(0xB23C0A)
    )

    static let emberDark = ThemePalette(
        background: black, surface: ThemeColor(0x1C120E), raised: ThemeColor(0x2A1B15),
        ink: ThemeColor(0xFBF1EA), muted: ThemeColor(0xAE9A8D), faint: ThemeColor(0x6A574B),
        separator: ThemeColor(0xFFFFFF, alpha: 0.08), hairline: darkHairline,
        accent: ThemeColor(0xFF6A2B), onAccent: ThemeColor(0x1A0700), accentText: ThemeColor(0xFF9A66),
        tint: ThemeColor(0xFF9A66, alpha: 0.14),
        strength: ThemeColor(0xFF8A4C), ride: ThemeColor(0x9DB4F2),
        controlTint: ThemeColor(0xC2410C)
    )
}
