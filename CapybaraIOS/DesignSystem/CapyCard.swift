import SwiftUI

/// Rounded card surface — the base container of every screen section.
///
/// `style` picks the chrome (issue #525): `.rim` is the ride-style card the whole app moves to
/// (radius 22, flat `surface`, a top-weighted rim light in dark mode); `.classic` is the
/// earlier e1 card (radius 20, +4 % white tint in dark). The ride screens pin `.classic` so
/// they stay pixel-identical while the rest of the app adopts `.rim`.
///
/// When an ancestor sets `capyCardMaxHeight` (the snap-card stack does), a card whose
/// content outgrows that cap keeps its chrome (background, padding, shadow) in place and
/// scrolls the content INSIDE the card frame instead of growing past the viewport:
/// view-aligned paging needs every card to fit the viewport, and the sets of a marathon
/// exercise stay reachable by scrolling within the card. Without the environment cap
/// (every other surface) the card sizes to its content exactly as before.
struct CapyCard<Content: View>: View {
    var style: CapyCardStyle = .rim
    var padding: CGFloat = CapyTheme.cardPadding
    @ViewBuilder var content: Content

    @Environment(\.capyCardMaxHeight) private var maxHeight
    /// Natural (uncapped) height of `content`. Measured on the content itself — inside
    /// the interior `ScrollView` the content keeps its natural height, so the cap never
    /// feeds back into the measurement and the card drops back to plain layout when its
    /// content shrinks below the budget again.
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        Group {
            if let budget = contentBudget, contentHeight > budget {
                ScrollView {
                    measuredContent
                }
                .frame(height: budget)
                .modifier(InteriorScrollHint())
            } else {
                measuredContent
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CapyCardChrome(style: style))
    }

    /// Vertical space the content may occupy before the card switches to interior
    /// scrolling: the environment cap minus the card's own padding ring.
    private var contentBudget: CGFloat? {
        guard let maxHeight else { return nil }
        return maxHeight - padding * 2
    }

    private var measuredContent: some View {
        content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                contentHeight = height
            }
    }
}

/// Shows that a viewport-capped card scrolls inside (issue #561): the scroll indicator flashes
/// when the card appears, and the bottom edge fades out while more content lies below it, so
/// the athlete sees there is more without trying. The fade lifts once the end is reached.
private struct InteriorScrollHint: ViewModifier {
    @State private var hasMoreBelow = true
    /// Bumped once, the first time the interior scroller overflows (see `body`).
    @State private var flashTrigger = 0

    /// Height of the bottom fade, in points.
    private static var fadeHeight: CGFloat { 28 }

    func body(content: Content) -> some View {
        content
            // Flash once the scroller first has more content than room. `onAppear: true`
            // fired while the freshly inserted scroller had no content size yet and never
            // showed in the simulator; the geometry change is the first moment it can.
            .scrollIndicatorsFlash(trigger: flashTrigger)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > geometry.containerSize.height + 1
            } action: { _, overflows in
                if overflows && flashTrigger == 0 { flashTrigger = 1 }
            }
            // Only a Bool crosses into the action, so this fires at the end of the content,
            // not on every scrolled frame.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY < geometry.contentSize.height - 1
            } action: { _, more in
                // A fade, not a movement, so it needs no Reduce Motion branch.
                withAnimation(CapyTheme.Motion.tap) {
                    hasMoreBelow = more
                }
            }
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(
                        colors: [.black, .black.opacity(hasMoreBelow ? 0 : 1)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: Self.fadeHeight)
                }
            }
    }
}

/// The two card chromes `CapyCard` can draw.
enum CapyCardStyle {
    /// Ride-style card (issue #525): radius `radiusCardRim`, flat `surface`, rim light (dark)
    /// or the soft e1 shadow (light).
    case rim
    /// The earlier e1 card: radius `radiusCard`, elevation tint (dark) or shadow (light).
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

extension EnvironmentValues {
    /// Maximum total height a `CapyCard` may occupy; nil (the default) means unlimited.
    /// Set by `SnapCardStack` so every card fits the viewport under view-aligned paging.
    @Entry var capyCardMaxHeight: CGFloat?
}
