import SwiftUI

/// Rounded card surface — the base container of every screen section (issue #956): flat
/// `surface` at `radiusCard` (18 pt) with a 0.5 pt `hairline` inside its edge, no shadow and no
/// rim. Text inside starts `cardPadding` (16 pt) in. Buttons inside take the in-card radius
/// (`capyInsideCard`).
struct CapyCard<Content: View>: View {
    var style: CapyCardStyle = .rim
    var padding: CGFloat = CapyTheme.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .environment(\.capyInsideCard, true)
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .capyRimSurface()
    }
}

/// Deprecated (issue #956): both former chromes draw the one card look now. Kept so existing
/// call sites compile; new code leaves `style` out.
enum CapyCardStyle {
    /// The card.
    case rim
    /// The card (formerly the e1 card of the ride screens).
    case classic
}
