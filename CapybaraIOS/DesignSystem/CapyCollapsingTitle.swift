import SwiftUI

/// A page that opens with its own large title (a day's page, a library ride, a ride's history)
/// shows the small title in the navigation bar only once the large one has scrolled away under
/// the bar, as the large titles of iOS do, so the name never stands twice on top of each other
/// (issue #1099).
///
/// `.capyCollapsingTitle(_:)` goes on the page, in place of `.navigationTitle`, around the
/// scrolling content; `.capyLargeTitle()` goes on the page's large title. A page whose large title
/// isn't on screen at all (a live ride) passes `collapses: false` and keeps its small title.
extension View {
    /// The page's small title, shown in the bar once the large title marked with
    /// `capyLargeTitle()` has scrolled under it; always shown while `collapses` is false.
    func capyCollapsingTitle(_ title: String, collapses: Bool = true) -> some View {
        modifier(CapyCollapsingTitle(title: title, collapses: collapses))
    }

    /// Marks the page's large title for `capyCollapsingTitle(_:)`. Does nothing on a page
    /// without it.
    func capyLargeTitle() -> some View {
        modifier(CapyLargeTitleMarker())
    }
}

/// Where the bar ends and where the large title ends, both in global coordinates, and whether
/// the title is under the bar. Only `isScrolledAway` is observed, so scrolling redraws nothing
/// until it flips.
@MainActor @Observable
final class CapyLargeTitleState {
    private(set) var isScrolledAway = false
    @ObservationIgnored var barBottom: CGFloat = 0 {
        didSet { update() }
    }
    @ObservationIgnored var titleBottom: CGFloat? {
        didSet { update() }
    }

    private func update() {
        // Until the title has been measured it counts as on screen: a page opens at its top.
        guard let titleBottom else { return }
        let away = titleBottom <= barBottom
        if away != isScrolledAway { isScrolledAway = away }
    }
}

private struct CapyCollapsingTitle: ViewModifier {
    let title: String
    let collapses: Bool

    @State private var state = CapyLargeTitleState()

    func body(content: Content) -> some View {
        content
            .environment(state)
            // The bar's lower edge is the page's top: a page is laid out below the bar, a scroll
            // view too, only its content runs on under it. The safe area inset names the same
            // edge once more; added on top, the small title stood there from the start.
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY
            } action: { bottom in
                state.barBottom = bottom
            }
            .navigationTitle(!collapses || state.isScrolledAway ? title : "")
    }
}

private struct CapyLargeTitleMarker: ViewModifier {
    @Environment(CapyLargeTitleState.self) private var state: CapyLargeTitleState?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).maxY
            } action: { bottom in
                // In a lazy stack the title leaves the hierarchy once far away; its last place,
                // under the bar, stays.
                state?.titleBottom = bottom
            }
    }
}
