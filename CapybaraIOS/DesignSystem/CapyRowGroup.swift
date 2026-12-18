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
/// does: at the card's text inset, or after the grey row symbol when the row has one.
struct CapyRowDivider: View {
    var afterBadge = false

    var body: some View {
        Rectangle()
            .fill(CapyTheme.separator)
            .frame(height: CapyTheme.hairlineWidth)
            .padding(.leading, CapyTheme.textInset + (afterBadge ? CapyTheme.rowSymbol + CapyTheme.space12 : 0))
            .background(CapyTheme.surface)
            .accessibilityHidden(true)
    }
}
