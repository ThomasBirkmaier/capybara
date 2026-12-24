import Foundation

/// The WCAG 2.x contrast ratio between two colors (issue #954): 1:1 (same) … 21:1 (black on
/// white). Text the athlete must read needs at least `minimumForText`.
nonisolated public enum ContrastRatio {
    /// WCAG AA for body text.
    public static let minimumForText = 4.5
    /// WCAG AA for graphics the athlete must make out (1.4.11): chart marks, bars, week marks.
    public static let minimumForGraphics = 3.0

    /// The ratio of `foreground` on `background`. A translucent foreground is first laid over
    /// the background, as the eye sees it; the background counts as opaque.
    public static func of(_ foreground: ThemeColor, on background: ThemeColor) -> Double {
        let opaqueBackground = background.opacity(1)
        let first = relativeLuminance(foreground.composited(over: opaqueBackground))
        let second = relativeLuminance(opaqueBackground)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// WCAG relative luminance: 0 (black) … 1 (white), of the color's opaque components.
    public static func relativeLuminance(_ color: ThemeColor) -> Double {
        0.2126 * linear(color.redComponent)
            + 0.7152 * linear(color.greenComponent)
            + 0.0722 * linear(color.blueComponent)
    }

    /// sRGB component (0 … 1) to linear light.
    private static func linear(_ component: Double) -> Double {
        component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
    }
}
