import Foundation

/// Pure depth math for the "lift" token (issue #184): an intensity-driven shadow/tint/scale
/// recipe so a focused card reads as a physical object lifted off the stack, rather than a flat
/// opacity swap. `intensity` is the animatable 0…1 knob (0 = flush with the stack, 1 = fully
/// lifted); callers drive it directly (e.g. from focus state) so the depth crossfades alongside
/// whatever other transition is already running. `variant` layers a state on top of `intensity`:
/// `.pressed` is the press-down look reserved for follow-up interactive surfaces, `.floating` is
/// the genuine "picked up" look driving the hold-and-drag reorder's lifted card (issue #289).
/// Dark recipe (issue #191, extending #184): rim light + tight white bloom + tint — no black
/// shadow, since a black-anchored dark ramp reads shadows as more mud than depth.
nonisolated public enum CardLift {

    /// The state layered on top of `intensity` — mutually exclusive, `.none` is the plain
    /// intensity-driven recipe used everywhere depth alone communicates focus.
    public enum Variant: Sendable {
        /// Today's plain recipe — no variant styling on top of `intensity`.
        case none
        /// Press-down: shrinks shadow/bloom throw by `pressedShadowMultiplier` (0.6×) and pins
        /// scale to `pressedScale` (0.98), independent of `intensity`. Numerically unchanged from
        /// the pre-#289 `pressed: Bool` branch. Reserved for follow-up interactive surfaces —
        /// nothing calls this yet.
        case pressed
        /// Picked up (issue #289): the hold-and-drag reorder's lifted card floats OFF the stack
        /// rather than pressing INTO it — a heavier, longer-thrown shadow (light) or brighter
        /// bloom + warmer tint (dark), and scale UP to `floatingScale` (1.02), independent of
        /// `intensity`, mirroring how `.pressed`'s scale is independent of it.
        case floating
    }

    /// Numeric style output — no SwiftUI dependency so this stays testable headlessly.
    public struct Style: Equatable, Sendable {
        public var shadowOpacity: Double
        public var shadowRadius: Double
        public var shadowYOffset: Double
        /// White bloom overlay opacity — dark mode only, zero in light mode.
        public var tintOpacity: Double
        /// Inner rim stroke opacity — dark mode only, zero in light mode. Never fully zero at
        /// rest in dark mode (see `darkRimRestOpacity`).
        public var rimOpacity: Double
        /// Tight white outer glow opacity — dark mode only, zero in light mode.
        public var bloomOpacity: Double
        /// Tight white outer glow radius — dark mode only, zero in light mode.
        public var bloomRadius: Double
        public var scale: Double

        public init(
            shadowOpacity: Double,
            shadowRadius: Double,
            shadowYOffset: Double,
            tintOpacity: Double,
            rimOpacity: Double,
            bloomOpacity: Double,
            bloomRadius: Double,
            scale: Double
        ) {
            self.shadowOpacity = shadowOpacity
            self.shadowRadius = shadowRadius
            self.shadowYOffset = shadowYOffset
            self.tintOpacity = tintOpacity
            self.rimOpacity = rimOpacity
            self.bloomOpacity = bloomOpacity
            self.bloomRadius = bloomRadius
            self.scale = scale
        }
    }

    /// Endpoint values at intensity 1, light scheme.
    private static let lightShadowOpacity = 0.12
    private static let lightShadowRadius = 18.0
    private static let lightShadowYOffset = 8.0

    /// Endpoint values at intensity 1, dark scheme. Dark has no shadow (see `style(...)`) —
    /// depth reads through tint + rim + bloom instead.
    private static let darkTintOpacity = 0.04

    /// Rim stroke opacity, dark only: `darkRimRestOpacity` is the hairline every stack card
    /// keeps at rest (intensity 0) so the dimmed stack still reads as layered; it ramps up to
    /// `darkRimFocusOpacity` at full intensity.
    private static let darkRimRestOpacity = 0.05
    private static let darkRimFocusOpacity = 0.12

    /// Tight white outer glow, dark only, endpoint values at intensity 1.
    private static let darkBloomOpacity = 0.10
    private static let darkBloomRadius = 6.0

    /// Pressed variant multiplier on shadow/bloom throw; scale is fixed, independent of intensity.
    private static let pressedShadowMultiplier = 0.6
    private static let pressedScale = 0.98

    /// Floating variant (issue #289): overrides/multipliers layered on the intensity-driven base
    /// endpoints above, expressed the same way the base recipe is — an endpoint value that still
    /// scales with the clamped intensity. Light gets a heavier shadow (opacity endpoint 0.16 vs
    /// the base 0.12) thrown 1.5× further (`floatingRadiusMultiplier` on radius AND y-offset).
    /// Dark gets a brighter bloom (opacity + radius, same 1.5× multiplier) and a warmer tint
    /// endpoint (0.06 vs the base 0.04); the rim is deliberately untouched — it stays purely
    /// intensity-driven, floating doesn't add a rim effect of its own. Scale rises to 1.02,
    /// independent of intensity, mirroring how `pressedScale` is independent of it.
    private static let floatingLightShadowOpacity = 0.16
    private static let floatingRadiusMultiplier = 1.5
    private static let floatingDarkTintOpacity = 0.06
    private static let floatingScale = 1.02

    /// Computes the depth style for a given intensity/variant/scheme combination.
    ///
    /// - Parameters:
    ///   - intensity: 0…1, clamped; 0 is fully neutral (no shadow/tint, scale 1) in light mode.
    ///     In dark mode intensity 0 is deliberately *not* fully neutral: it keeps the rest-state
    ///     rim hairline (`darkRimRestOpacity`) so the dimmed stack still reads as layered.
    ///   - variant: `.none` for the plain recipe, `.pressed` for the press-down look, `.floating`
    ///     for the picked-up look (issue #289) — see `Variant`'s doc comments for the numeric
    ///     recipes.
    ///   - isDark: selects the light shadow-only recipe or the dark rim+bloom+tint recipe.
    /// - Returns: the numeric style to render.
    public static func style(intensity: Double, variant: Variant, isDark: Bool) -> Style {
        let clamped = min(max(intensity, 0), 1)
        let isFloating = variant == .floating

        let shadowOpacity: Double
        let shadowRadius: Double
        let shadowYOffset: Double
        let tintOpacity: Double
        let rimOpacity: Double
        let bloomOpacity: Double
        let bloomRadius: Double

        if isDark {
            shadowOpacity = 0
            shadowRadius = 0
            shadowYOffset = 0
            let tintEndpoint = isFloating ? floatingDarkTintOpacity : darkTintOpacity
            tintOpacity = tintEndpoint * clamped
            rimOpacity = darkRimRestOpacity + (darkRimFocusOpacity - darkRimRestOpacity) * clamped
            let bloomOpacityEndpoint = isFloating ? darkBloomOpacity * floatingRadiusMultiplier : darkBloomOpacity
            bloomOpacity = bloomOpacityEndpoint * clamped
            let bloomRadiusEndpoint = isFloating ? darkBloomRadius * floatingRadiusMultiplier : darkBloomRadius
            bloomRadius = bloomRadiusEndpoint * clamped
        } else {
            let shadowOpacityEndpoint = isFloating ? floatingLightShadowOpacity : lightShadowOpacity
            shadowOpacity = shadowOpacityEndpoint * clamped
            let shadowRadiusEndpoint = isFloating ? lightShadowRadius * floatingRadiusMultiplier : lightShadowRadius
            shadowRadius = shadowRadiusEndpoint * clamped
            let shadowYOffsetEndpoint = isFloating
                ? lightShadowYOffset * floatingRadiusMultiplier : lightShadowYOffset
            shadowYOffset = shadowYOffsetEndpoint * clamped
            tintOpacity = 0
            rimOpacity = 0
            bloomOpacity = 0
            bloomRadius = 0
        }

        let isPressed = variant == .pressed
        return Style(
            shadowOpacity: shadowOpacity,
            shadowRadius: isPressed ? shadowRadius * pressedShadowMultiplier : shadowRadius,
            shadowYOffset: isPressed ? shadowYOffset * pressedShadowMultiplier : shadowYOffset,
            tintOpacity: tintOpacity,
            rimOpacity: rimOpacity,
            bloomOpacity: bloomOpacity,
            bloomRadius: isPressed ? bloomRadius * pressedShadowMultiplier : bloomRadius,
            scale: isPressed ? pressedScale : (isFloating ? floatingScale : 1)
        )
    }
}
