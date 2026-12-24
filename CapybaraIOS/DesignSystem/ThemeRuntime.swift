import SwiftUI
import UIKit
import os
import CapybaraDesignTokens

/// The scheme every `CapyTheme` color resolves against (issue #954). UIKit asks a dynamic
/// color for its value on whatever thread renders, so this is a lock-protected, nonisolated
/// copy — never the main-actor `ThemeStore`, which only writes it.
nonisolated enum ThemeRuntime {
    private static let current = OSAllocatedUnfairLock(initialState: AppearanceTheme.defaultTheme)

    /// The applied scheme. Written by `ThemeStore` before the tabs are built anew.
    static var theme: AppearanceTheme {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    /// Light or dark for a trait collection; unspecified counts as light.
    static func mode(for traits: UITraitCollection) -> ThemeMode {
        traits.userInterfaceStyle == .dark ? .dark : .light
    }

    /// `theme`'s palette for a trait collection: its light/dark mode, and the stronger quiet
    /// marks and edges when the athlete turned on Increase Contrast (Settings › Accessibility).
    static func palette(of theme: AppearanceTheme, for traits: UITraitCollection) -> ThemePalette {
        let palette = theme.palette(mode(for: traits))
        return traits.accessibilityContrast == .high ? palette.increasedContrast() : palette
    }
}

/// Builds the dynamic colors behind `CapyTheme`'s roles. Nonisolated, so the providers it hands
/// UIKit read only the lock-protected `ThemeRuntime` and the package's value types.
nonisolated enum ThemeColorResolver {
    /// A role of the applied scheme, in the current light/dark mode.
    static func role(_ role: @escaping @Sendable (ThemePalette) -> ThemeColor) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(themeColor: role(ThemeRuntime.palette(of: ThemeRuntime.theme, for: traits)))
        })
    }

    /// A role of one fixed scheme, in the current light/dark mode.
    static func role(
        of theme: AppearanceTheme, _ role: @escaping @Sendable (ThemePalette) -> ThemeColor
    ) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(themeColor: role(ThemeRuntime.palette(of: theme, for: traits)))
        })
    }

    /// A color that is the same in every scheme (zones, heart rate, success, caution).
    static func fixed(_ role: @escaping @Sendable (FixedPalette) -> ThemeColor) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(themeColor: role(FixedPalette.palette(for: ThemeRuntime.mode(for: traits))))
        })
    }
}

nonisolated extension UIColor {
    /// A token color as an sRGB `UIColor`.
    convenience init(themeColor: ThemeColor) {
        self.init(
            red: CGFloat(themeColor.redComponent),
            green: CGFloat(themeColor.greenComponent),
            blue: CGFloat(themeColor.blueComponent),
            alpha: CGFloat(themeColor.alpha)
        )
    }
}
