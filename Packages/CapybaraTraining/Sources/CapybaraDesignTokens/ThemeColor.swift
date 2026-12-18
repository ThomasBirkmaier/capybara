import Foundation

/// One sRGB color of the design tokens (issue #954): 8-bit red, green and blue plus an opacity.
/// Foundation-only, so the app, its tests and later the widget extension read the same values;
/// the app turns it into a `UIColor`/`Color` at its edge.
nonisolated public struct ThemeColor: Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    /// 0 (transparent) … 1 (opaque).
    public let alpha: Double

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = min(max(alpha, 0), 1)
    }

    /// A color from its hex value, written as in the mockup: `ThemeColor(0x5B47E0)`.
    public init(_ rgb: UInt32, alpha: Double = 1) {
        self.init(
            red: UInt8((rgb >> 16) & 0xFF),
            green: UInt8((rgb >> 8) & 0xFF),
            blue: UInt8(rgb & 0xFF),
            alpha: alpha
        )
    }

    /// The same color at another opacity.
    public func opacity(_ alpha: Double) -> ThemeColor {
        ThemeColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// `#RRGGBB`, upper case, without the opacity.
    public var hex: String {
        "#" + [red, green, blue].map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return byte < 0x10 ? "0" + digits : digits
        }.joined()
    }

    /// The components as 0 … 1, for `UIColor(red:green:blue:alpha:)`.
    public var redComponent: Double { Double(red) / 255 }
    public var greenComponent: Double { Double(green) / 255 }
    public var blueComponent: Double { Double(blue) / 255 }

    /// This color laid over `background` (which is taken as opaque), as the eye sees it: a
    /// translucent tint or separator over a card. An opaque color returns itself.
    public func composited(over background: ThemeColor) -> ThemeColor {
        guard alpha < 1 else { return self }
        func channel(_ top: UInt8, _ bottom: UInt8) -> UInt8 {
            UInt8((Double(top) * alpha + Double(bottom) * (1 - alpha)).rounded())
        }
        return ThemeColor(
            red: channel(red, background.red),
            green: channel(green, background.green),
            blue: channel(blue, background.blue)
        )
    }
}
