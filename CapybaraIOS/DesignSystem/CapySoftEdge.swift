import SwiftUI

/// The soft edge above a bar pinned to the bottom of a scrolling page (issue #1098): the page
/// fades into the ground over a short height instead of breaking off hard at the bar, which shows
/// that more lies below. It never takes a tap and VoiceOver skips it.
struct CapySoftEdge: View {
    static let height: CGFloat = 24

    var body: some View {
        LinearGradient(
            colors: [CapyTheme.background.opacity(0), CapyTheme.background],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Draws `CapySoftEdge` just above this bottom bar, over the end of the page behind it. The
    /// bar keeps its own ground.
    func capySoftEdge() -> some View {
        background(alignment: .top) {
            CapySoftEdge()
                .offset(y: -CapySoftEdge.height)
        }
    }
}
