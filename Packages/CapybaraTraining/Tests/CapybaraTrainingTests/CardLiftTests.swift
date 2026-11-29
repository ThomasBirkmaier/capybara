import Testing
@testable import CapybaraTraining

@Suite("CardLift")
struct CardLiftTests {

    @Test func sr_58663614_ak_twfk_neutralAtZeroIntensityLight() {
        let style = CardLift.style(intensity: 0, variant: .none, isDark: false)
        #expect(style == CardLift.Style(
            shadowOpacity: 0, shadowRadius: 0, shadowYOffset: 0,
            tintOpacity: 0, rimOpacity: 0, bloomOpacity: 0, bloomRadius: 0, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_neutralAtZeroIntensityDark() {
        // Dark intensity 0 is deliberately not fully neutral: the rest-state rim hairline
        // (0.05) stays so the dimmed stack still reads as layered.
        let style = CardLift.style(intensity: 0, variant: .none, isDark: true)
        #expect(style == CardLift.Style(
            shadowOpacity: 0, shadowRadius: 0, shadowYOffset: 0,
            tintOpacity: 0, rimOpacity: 0.05, bloomOpacity: 0, bloomRadius: 0, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_endpointAtFullIntensityLight() {
        let style = CardLift.style(intensity: 1, variant: .none, isDark: false)
        #expect(style == CardLift.Style(
            shadowOpacity: 0.12, shadowRadius: 18, shadowYOffset: 8,
            tintOpacity: 0, rimOpacity: 0, bloomOpacity: 0, bloomRadius: 0, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_endpointAtFullIntensityDark() {
        // No black shadow in dark mode (issue #191) — depth reads via tint + rim + bloom.
        let style = CardLift.style(intensity: 1, variant: .none, isDark: true)
        #expect(style == CardLift.Style(
            shadowOpacity: 0, shadowRadius: 0, shadowYOffset: 0,
            tintOpacity: 0.04, rimOpacity: 0.12, bloomOpacity: 0.10, bloomRadius: 6, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_lightZeroAcrossIntensitiesHasNoDarkOnlyEffects() {
        for intensity in [0.0, 0.5, 1.0] {
            let style = CardLift.style(intensity: intensity, variant: .none, isDark: false)
            #expect(style.tintOpacity == 0)
            #expect(style.rimOpacity == 0)
            #expect(style.bloomOpacity == 0)
            #expect(style.bloomRadius == 0)
        }
    }

    @Test func sr_58663614_ak_twfk_clampsBelowZero() {
        let style = CardLift.style(intensity: -0.5, variant: .none, isDark: false)
        #expect(style == CardLift.Style(
            shadowOpacity: 0, shadowRadius: 0, shadowYOffset: 0,
            tintOpacity: 0, rimOpacity: 0, bloomOpacity: 0, bloomRadius: 0, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_clampsAboveOne() {
        // Dark above-1 clamps to the intensity-1 values.
        let style = CardLift.style(intensity: 2, variant: .none, isDark: true)
        #expect(style == CardLift.Style(
            shadowOpacity: 0, shadowRadius: 0, shadowYOffset: 0,
            tintOpacity: 0.04, rimOpacity: 0.12, bloomOpacity: 0.10, bloomRadius: 6, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_linearMidpointLight() {
        let style = CardLift.style(intensity: 0.5, variant: .none, isDark: false)
        #expect(style == CardLift.Style(
            shadowOpacity: 0.06, shadowRadius: 9, shadowYOffset: 4,
            tintOpacity: 0, rimOpacity: 0, bloomOpacity: 0, bloomRadius: 0, scale: 1
        ))
    }

    @Test func sr_58663614_ak_twfk_linearMidpointDark() {
        let style = CardLift.style(intensity: 0.5, variant: .none, isDark: true)
        #expect(style.shadowOpacity == 0)
        #expect(style.shadowRadius == 0)
        #expect(style.shadowYOffset == 0)
        #expect(abs(style.tintOpacity - 0.02) < 0.0001)
        #expect(abs(style.rimOpacity - 0.085) < 0.0001)
        #expect(abs(style.bloomOpacity - 0.05) < 0.0001)
        #expect(abs(style.bloomRadius - 3) < 0.0001)
        #expect(style.scale == 1)
    }

    @Test func sr_58663614_ak_cjtn_pressedShrinksShadowAndScalesDownLight() {
        let style = CardLift.style(intensity: 1, variant: .pressed, isDark: false)
        #expect(style.shadowOpacity == 0.12)
        #expect(abs(style.shadowRadius - 10.8) < 0.0001)
        #expect(abs(style.shadowYOffset - 4.8) < 0.0001)
        #expect(style.tintOpacity == 0)
        #expect(style.rimOpacity == 0)
        #expect(style.bloomOpacity == 0)
        #expect(style.bloomRadius == 0)
        #expect(style.scale == 0.98)
    }

    @Test func sr_58663614_ak_cjtn_pressedShrinksBloomAndScalesDownDark() {
        let style = CardLift.style(intensity: 1, variant: .pressed, isDark: true)
        #expect(style.shadowOpacity == 0)
        #expect(style.shadowRadius == 0)
        #expect(style.shadowYOffset == 0)
        #expect(style.tintOpacity == 0.04)
        #expect(style.rimOpacity == 0.12)
        #expect(style.bloomOpacity == 0.10)
        #expect(abs(style.bloomRadius - 3.6) < 0.0001)
        #expect(style.scale == 0.98)
    }

    @Test func sr_58663614_ak_cjtn_pressedScaleIsIndependentOfIntensity() {
        let style = CardLift.style(intensity: 0, variant: .pressed, isDark: false)
        #expect(style.scale == 0.98)
    }

    // MARK: - Floating (issue #289)

    @Test func sr_58663614_ak_cjtn_floatingEndpointAtFullIntensityLight() {
        let style = CardLift.style(intensity: 1, variant: .floating, isDark: false)
        #expect(style.shadowOpacity == 0.16)
        #expect(style.shadowRadius == 27)
        #expect(style.shadowYOffset == 12)
        #expect(style.tintOpacity == 0)
        #expect(style.rimOpacity == 0)
        #expect(style.bloomOpacity == 0)
        #expect(style.bloomRadius == 0)
        #expect(style.scale == 1.02)
    }

    @Test func sr_58663614_ak_cjtn_floatingEndpointAtFullIntensityDark() {
        // No black shadow in dark mode (issue #191) — depth reads via tint + rim + bloom, same
        // as the base recipe; floating just brightens the bloom/tint and leaves the rim alone.
        let style = CardLift.style(intensity: 1, variant: .floating, isDark: true)
        #expect(style.shadowOpacity == 0)
        #expect(style.shadowRadius == 0)
        #expect(style.shadowYOffset == 0)
        #expect(abs(style.bloomOpacity - 0.15) < 0.0001)
        #expect(style.bloomRadius == 9)
        #expect(style.tintOpacity == 0.06)
        #expect(style.rimOpacity == 0.12)
        #expect(style.scale == 1.02)
    }

    @Test func sr_58663614_ak_cjtn_floatingScaleIsIndependentOfIntensity() {
        let style = CardLift.style(intensity: 0, variant: .floating, isDark: false)
        #expect(style.scale == 1.02)
    }

    @Test func sr_58663614_ak_cjtn_floatingIntensityZeroLightIsShadowless() {
        let style = CardLift.style(intensity: 0, variant: .floating, isDark: false)
        #expect(style.shadowOpacity == 0)
        #expect(style.shadowRadius == 0)
        #expect(style.shadowYOffset == 0)
    }
}
