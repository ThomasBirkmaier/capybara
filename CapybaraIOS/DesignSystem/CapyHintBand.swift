import SwiftUI

/// Hint band (issue #525) for suggestions the athlete confirms or waves away — the daily-form
/// adjustment, a missed training day. A card (radius 18, issue #956) in caution yellow at 10 %
/// with a hairline edge, title in `cautionText`, a message and two buttons in the in-card shape
/// (radius 10). Present it with `.transition(.capyHint(reduceMotion:))` so it slides in.
struct CapyHintBand: View {
    let title: String
    let message: String
    let acceptTitle: String
    let declineTitle: String
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            Text(title)
                .font(.capyCardTitle)
                .foregroundStyle(CapyTheme.cautionText)
            Text(message)
                .font(.capyLabel)
                .foregroundStyle(CapyTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CapyTheme.space8) { buttons }
                VStack(alignment: .leading, spacing: CapyTheme.space8) { buttons }
            }
            .font(.capyLabel.weight(.semibold))
            .buttonStyle(.capyPress)
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.caution.opacity(0.10))
        .accessibilityElement(children: .contain)
    }

    private var buttonShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: onAccept) {
            Text(acceptTitle)
                .foregroundStyle(CapyTheme.cautionText)
                .padding(.horizontal, CapyTheme.space16)
                .frame(minHeight: CapyTheme.minTarget)
                .background(buttonShape.fill(CapyTheme.caution.opacity(0.14)))
        }
        Button(action: onDecline) {
            Text(declineTitle)
                .foregroundStyle(CapyTheme.ink)
                .padding(.horizontal, CapyTheme.space16)
                .frame(minHeight: CapyTheme.minTarget)
                .background(buttonShape.fill(CapyTheme.surface))
                .overlay(buttonShape.strokeBorder(CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth))
        }
    }
}
