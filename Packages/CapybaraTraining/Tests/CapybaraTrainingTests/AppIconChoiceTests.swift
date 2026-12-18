import Testing
@testable import CapybaraTraining

/// `AppIconChoice`: which home-screen icon each color scheme shows, and when the app sets it (#959).
@Suite("AppIconChoice")
struct AppIconChoiceTests {

    @Test("Graphite, Fjord, Moss and Ember set their own icon")
    func sr_1e7687_ak_ds52_otherSchemesSetTheirOwnIcon() {
        let expected = [
            "graphite": "AppIcon-Graphite",
            "fjord": "AppIcon-Fjord",
            "moss": "AppIcon-Moss",
            "ember": "AppIcon-Ember"
        ]
        for (rawValue, iconName) in expected {
            #expect(AppIconChoice.iconName(forThemeRawValue: rawValue) == iconName)
            let decision = AppIconChoice.decision(
                themeRawValue: rawValue, currentIconName: nil, supportsAlternateIcons: true, isSkipped: false
            )
            #expect(decision == .set(iconName))
        }
        let fromAnother = AppIconChoice.decision(
            themeRawValue: "moss", currentIconName: "AppIcon-Ember", supportsAlternateIcons: true, isSkipped: false
        )
        #expect(fromAnother == .set("AppIcon-Moss"))
    }

    @Test("Lavender sets the primary icon")
    func sr_1e7687_ak_cmj8_lavenderSetsThePrimaryIcon() {
        #expect(AppIconChoice.iconName(forThemeRawValue: "lavender") == nil)
        let decision = AppIconChoice.decision(
            themeRawValue: "lavender", currentIconName: "AppIcon-Fjord", supportsAlternateIcons: true, isSkipped: false
        )
        #expect(decision == .set(nil))
    }

    @Test("An unknown scheme shows the primary icon")
    func sr_1e7687_ak_z1cm_unknownSchemeShowsThePrimaryIcon() {
        for rawValue in ["", "neon", "Graphite", "AppIcon-Moss"] {
            #expect(AppIconChoice.iconName(forThemeRawValue: rawValue) == nil)
        }
        let decision = AppIconChoice.decision(
            themeRawValue: "neon", currentIconName: "AppIcon-Graphite", supportsAlternateIcons: true, isSkipped: false
        )
        #expect(decision == .set(nil))
    }

    @Test("The icon already shown is left alone")
    func sr_1e7687_ak_w8t5_matchingIconIsLeftAlone() {
        let same = AppIconChoice.decision(
            themeRawValue: "fjord", currentIconName: "AppIcon-Fjord", supportsAlternateIcons: true, isSkipped: false
        )
        #expect(same == .keep)
        let primary = AppIconChoice.decision(
            themeRawValue: "lavender", currentIconName: nil, supportsAlternateIcons: true, isSkipped: false
        )
        #expect(primary == .keep)
        let unknownOnPrimary = AppIconChoice.decision(
            themeRawValue: "neon", currentIconName: nil, supportsAlternateIcons: true, isSkipped: false
        )
        #expect(unknownOnPrimary == .keep)
    }

    @Test("No change without support for alternate icons or when a test launch skips it")
    func sr_1e7687_ak_xtyj_unsupportedOrSkippedKeepsTheIcon() {
        let unsupported = AppIconChoice.decision(
            themeRawValue: "ember", currentIconName: nil, supportsAlternateIcons: false, isSkipped: false
        )
        #expect(unsupported == .keep)
        let skipped = AppIconChoice.decision(
            themeRawValue: "ember", currentIconName: nil, supportsAlternateIcons: true, isSkipped: true
        )
        #expect(skipped == .keep)
    }

    @Test("Every alternate icon is one of the build setting's sets")
    func sr_1e7687_ak_ds52_everyAlternateIconIsAnIconSet() {
        let sets: Set<String> = ["AppIcon-Graphite", "AppIcon-Fjord", "AppIcon-Moss", "AppIcon-Ember"]
        #expect(Set(AppIconChoice.alternateIconNames.values) == sets)
        #expect(AppIconChoice.alternateIconNames["lavender"] == nil)
    }
}
