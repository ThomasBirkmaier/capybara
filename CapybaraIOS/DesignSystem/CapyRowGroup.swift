import SwiftUI

/// Several rows in one card (issues #947, #956), like the Plan tab's Claude actions and its
/// blocks: the one list card. A `surface` card at `radiusCard` with a hairline edge that clips
/// what it holds. The rows bring no card of their own (`PlanBlockRowLabel(card: false)`); a
/// `CapyRowDivider` between two rows draws the separator, starting where the text does.
struct CapyRowGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusCard, style: .continuous)
        VStack(spacing: 0) {
            content
        }
        .environment(\.capyInsideCard, true)
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .background(shape.fill(CapyTheme.surface))
        // The hairline sits above the rows, whose own `surface` background would cover it.
        .overlay(
            shape
                .strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth)
                .allowsHitTesting(false)
        )
    }
}

/// The 0.5 pt separator between two rows of a `CapyRowGroup`. It starts where the row's text
/// does: at the card's text inset, after the grey row symbol when the row has one, or after the
/// week strip's session mark (`CapySessionRowMark`, issue #1034).
struct CapyRowDivider: View {
    var afterBadge = false
    var afterMark = false
    /// Between blocks inside a padded card (`CapyCard`), whose text already starts at the inset.
    var insidePaddedCard = false

    private var leading: CGFloat {
        if insidePaddedCard { return 0 }
        if afterMark { return CapyTheme.textInset + CapyWeekStrip.markSize + CapyTheme.space12 }
        return CapyTheme.textInset + (afterBadge ? CapyTheme.rowSymbol + CapyTheme.space12 : 0)
    }

    var body: some View {
        Rectangle()
            .fill(CapyTheme.separator)
            .frame(height: CapyTheme.hairlineWidth)
            .padding(.leading, leading)
            .background(CapyTheme.surface)
            .accessibilityHidden(true)
    }
}

extension View {
    /// A row's long-press menu only where it has something to offer (issue #1034: rows outside a
    /// system list carry their delete or remove here instead of a swipe); a row without one keeps
    /// no menu, so a long press doesn't lift it for nothing.
    @ViewBuilder
    func capyRowMenu<Items: View>(isEnabled: Bool, @ViewBuilder _ menu: () -> Items) -> some View {
        if isEnabled {
            let items = menu()
            contextMenu { items }
        } else {
            self
        }
    }
}
