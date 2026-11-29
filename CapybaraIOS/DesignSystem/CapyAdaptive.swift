import SwiftUI

// Helpers for the accessibility type sizes (issue #698, design spec: layouts with several
// columns reflow there instead of truncating).

/// Its content side by side; one under the other, leading, at the accessibility type sizes.
/// Don't put a `Spacer` inside: stacked it would stretch downwards. Give the leading item
/// `.frame(maxWidth: .infinity, alignment: .leading)` instead.
struct CapyAdaptiveStack<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat = CapyTheme.space12
    var stackedSpacing: CGFloat = CapyTheme.space4
    @ViewBuilder var content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: stackedSpacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content() }
    }
}

private struct CapySingleLine: ViewModifier {
    let wrapsTo: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.lineLimit(dynamicTypeSize.isAccessibilitySize ? wrapsTo : 1)
    }
}

extension View {
    /// One line at the ordinary type sizes; at the accessibility sizes the text may wrap onto
    /// `wrapsTo` lines instead of being cut off.
    func capySingleLine(wrapsTo: Int = 3) -> some View {
        modifier(CapySingleLine(wrapsTo: wrapsTo))
    }
}

/// Tiles of equal width in one row; in two columns at the accessibility type sizes, where four
/// values beside each other are cut off.
struct CapyTileRow<Content: View>: View {
    var spacing: CGFloat = CapyTheme.space12
    @ViewBuilder var content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 2),
                alignment: .leading, spacing: spacing
            ) { content() }
        } else {
            HStack(alignment: .top, spacing: spacing) { content() }
        }
    }
}

/// A row of `count` equal buttons (the 1–10 effort scale); two rows of half as many at the
/// accessibility type sizes, where ten numbers no longer fit side by side.
struct CapyScaleRow<Content: View>: View {
    var count = 10
    @ViewBuilder var content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let perRow = dynamicTypeSize.isAccessibilitySize ? (count + 1) / 2 : count
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: CapyTheme.space4), count: perRow),
            spacing: CapyTheme.space4
        ) {
            content()
        }
    }
}
