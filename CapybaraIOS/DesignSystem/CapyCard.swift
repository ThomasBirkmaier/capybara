import SwiftUI

/// Rounded card surface — the base container of every screen section.
///
/// `style` picks the chrome (issue #525): `.rim` is the ride-style card the whole app moves to
/// (radius 22, flat `surface`, no shadow or glow, issue #803); `.classic` is the
/// earlier e1 card (radius 20, +4 % white tint in dark). The ride screens pin `.classic` so
/// they stay pixel-identical while the rest of the app adopts `.rim`.
struct CapyCard<Content: View>: View {
    var style: CapyCardStyle = .rim
    var padding: CGFloat = CapyTheme.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(CapyCardChrome(style: style))
    }
}

/// The two card chromes `CapyCard` can draw.
enum CapyCardStyle {
    /// Ride-style card (issue #525): radius `radiusCardRim`, flat `surface`, no shadow or glow.
    case rim
    /// The earlier e1 card: radius `radiusCard`, elevation tint (dark), no shadow (issue #803).
    case classic
}

private struct CapyCardChrome: ViewModifier {
    let style: CapyCardStyle

    func body(content: Content) -> some View {
        switch style {
        case .classic: content.capyElevatedBackground(.card)
        case .rim: content.capyRimSurface()
        }
    }
}
