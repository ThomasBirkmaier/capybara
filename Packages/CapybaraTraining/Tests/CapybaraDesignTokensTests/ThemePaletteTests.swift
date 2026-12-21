import Foundation
import Testing
import CapybaraDesignTokens

/// Issue #954: the five schemes' roles, their contrast and the fixed zone colors.
struct ThemePaletteTests {

    /// Every scheme in both modes: the ten variants the contrast promise covers.
    private static let variants: [(AppearanceTheme, ThemeMode)] = AppearanceTheme.allCases.flatMap { theme in
        ThemeMode.allCases.map { (theme, $0) }
    }

    @Test("The schemes are offered in the mockup's order, Lavender first")
    func sr_c27fca_ak_x8sz_schemesInOrder() {
        #expect(AppearanceTheme.allCases == [.lavender, .graphite, .fjord, .moss, .ember])
        #expect(AppearanceTheme.allCases.map(\.rawValue) == ["lavender", "graphite", "fjord", "moss", "ember"])
        #expect(AppearanceTheme.defaultTheme == .lavender)
    }

    @Test("Text roles reach 4.5:1 in all ten variants")
    func sr_c27fca_ak_y92f_textContrastInAllVariants() {
        let minimum = ContrastRatio.minimumForText
        for (theme, mode) in Self.variants {
            let palette = theme.palette(mode)
            let label = "\(theme.rawValue) \(mode.rawValue)"
            // The primary button: accent text on the tint, laid over a card.
            let button = palette.tint.composited(over: palette.surface)
            let checks: [(String, Double)] = [
                ("accentText on surface", ContrastRatio.of(palette.accentText, on: palette.surface)),
                ("onAccent on accent", ContrastRatio.of(palette.onAccent, on: palette.accent)),
                ("muted on surface", ContrastRatio.of(palette.muted, on: palette.surface)),
                ("muted on background", ContrastRatio.of(palette.muted, on: palette.background)),
                ("accentText on tint", ContrastRatio.of(palette.accentText, on: button)),
                ("ink on surface", ContrastRatio.of(palette.ink, on: palette.surface))
            ]
            for (name, ratio) in checks {
                #expect(ratio >= minimum, "\(label): \(name) is \(ratio)")
            }
        }
    }

    @Test("Dark mode's ground is pure black in every scheme")
    func sr_c27fca_ak_y92f_darkGroundIsBlack() {
        for theme in AppearanceTheme.allCases {
            #expect(theme.palette(.dark).background == ThemeColor(0x000000))
        }
    }

    @Test("The palettes carry the mockup's values")
    func sr_c27fca_ak_y92f_mockupValues() {
        let lavender = AppearanceTheme.lavender.palette(.light)
        #expect(lavender.accent.hex == "#5B47E0")
        #expect(lavender.accentText.hex == "#5240D6")
        #expect(lavender.ride.hex == "#D2436E")
        #expect(lavender.tint == ThemeColor(0x5B47E0, alpha: 0.10))
        let graphiteDark = AppearanceTheme.graphite.palette(.dark)
        #expect(graphiteDark.accent.hex == "#F4F4F4")
        #expect(graphiteDark.onAccent.hex == "#000000")
        #expect(graphiteDark.strength.hex == "#6A8DFF")
        #expect(AppearanceTheme.ember.palette(.dark).ride.hex == "#6B97FF")
        #expect(AppearanceTheme.fjord.palette(.light).strength.hex == "#0A7C90")
        #expect(AppearanceTheme.moss.palette(.dark).accentText.hex == "#7BD09A")
    }

    @Test("Zones Z1 to Z7 are the same in every scheme")
    func sr_c27fca_ak_rpm0_zonesIdenticalAcrossThemes() {
        for mode in ThemeMode.allCases {
            let lavender = AppearanceTheme.lavender.fixedPalette(mode)
            #expect(lavender.zones.count == FixedPalette.zoneCount)
            #expect(Set(lavender.zones).count == FixedPalette.zoneCount)
            for theme in AppearanceTheme.allCases {
                let fixed = theme.fixedPalette(mode)
                #expect(fixed.zones == lavender.zones, "\(theme.rawValue) \(mode.rawValue)")
                #expect(fixed.heartRate == lavender.heartRate)
            }
        }
        #expect(FixedPalette.palette(for: .light).zone(4).hex == "#E0A800")
        #expect(FixedPalette.palette(for: .dark).zone(4).hex == "#F2C230")
    }

    @Test("A zone number outside 1 to 7 clamps to the nearest zone")
    func sr_c27fca_ak_rpm0_zoneNumbersClamp() {
        let fixed = FixedPalette.palette(for: .light)
        #expect(fixed.zone(0) == fixed.zone(1))
        #expect(fixed.zone(9) == fixed.zone(7))
        #expect(fixed.zone(3).hex == "#1E9E66")
    }

    @Test("Fixed text colors reach 4.5:1 on every card")
    func sr_c27fca_ak_y92f_fixedTextContrast() {
        for (theme, mode) in Self.variants {
            let surface = theme.palette(mode).surface
            let fixed = FixedPalette.palette(for: mode)
            let caution = ContrastRatio.of(fixed.caution, on: surface)
            let success = ContrastRatio.of(fixed.success, on: surface)
            #expect(caution >= ContrastRatio.minimumForText, "\(theme.rawValue) \(mode.rawValue): caution \(caution)")
            #expect(success >= ContrastRatio.minimumForText, "\(theme.rawValue) \(mode.rawValue): success \(success)")
        }
    }

    @Test("A success tag's label reaches 4.5:1 on its wash over every card and ground")
    func sr_c27fca_ak_y92f_successTagContrast() {
        for (theme, mode) in Self.variants {
            let palette = theme.palette(mode)
            let fixed = FixedPalette.palette(for: mode)
            for ground in [palette.surface, palette.background] {
                let wash = fixed.successTint.composited(over: ground)
                let ratio = ContrastRatio.of(fixed.successText, on: wash)
                #expect(ratio >= ContrastRatio.minimumForText, "\(theme.rawValue) \(mode.rawValue): \(ratio)")
            }
            let onCard = ContrastRatio.of(fixed.successText, on: palette.surface)
            #expect(onCard >= ContrastRatio.minimumForText, "\(theme.rawValue) \(mode.rawValue): \(onCard)")
        }
        #expect(FixedPalette.palette(for: .dark).successText == FixedPalette.palette(for: .dark).success)
    }

    @Test("A caution tag's label reaches 4.5:1 on its wash over every card")
    func sr_c27fca_ak_y92f_cautionTagContrast() {
        for (theme, mode) in Self.variants {
            let fixed = FixedPalette.palette(for: mode)
            // The caution fill is zone 4; a tag lays it at 14 % over the card.
            let wash = fixed.zone(4).opacity(0.14).composited(over: theme.palette(mode).surface)
            let ratio = ContrastRatio.of(fixed.caution, on: wash)
            #expect(ratio >= ContrastRatio.minimumForText, "\(theme.rawValue) \(mode.rawValue): \(ratio)")
        }
    }

    @Test("The contrast ratio follows WCAG")
    func sr_c27fca_ak_y92f_contrastFormula() {
        let black = ThemeColor(0x000000), white = ThemeColor(0xFFFFFF)
        #expect(abs(ContrastRatio.of(black, on: white) - 21) < 0.001)
        #expect(abs(ContrastRatio.of(white, on: white) - 1) < 0.001)
        #expect(ContrastRatio.of(black, on: white) == ContrastRatio.of(white, on: black))
        // #767676 on white is the classic AA borderline, 4.54:1.
        #expect(abs(ContrastRatio.of(ThemeColor(0x767676), on: white) - 4.54) < 0.01)
        // A translucent color is laid over the ground first: black at 50 % on white is #808080.
        #expect(ThemeColor(0x000000, alpha: 0.5).composited(over: white) == ThemeColor(0x808080))
    }
}
