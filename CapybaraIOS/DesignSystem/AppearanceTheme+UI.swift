import SwiftUI
import CapybaraDesignTokens

extension AppearanceTheme {
    /// The scheme's name in Settings › Appearance.
    var displayName: String {
        switch self {
        case .lavender: String(localized: "Lavender")
        case .graphite: String(localized: "Graphite")
        case .fjord: String(localized: "Fjord")
        case .moss: String(localized: "Moss")
        case .ember: String(localized: "Ember")
        }
    }

    /// One line on what the scheme looks like.
    var summary: String {
        switch self {
        case .lavender: String(localized: "Capybara’s calm violet")
        case .graphite: String(localized: "Black and white, color only for data")
        case .fjord: String(localized: "Glacier blue and pale sand")
        case .moss: String(localized: "Lichen green and clay")
        case .ember: String(localized: "Glowing orange")
        }
    }
}
