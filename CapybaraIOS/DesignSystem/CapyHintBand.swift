import SwiftUI

/// Hint band (issue #525) for suggestions the athlete confirms or waves away — the daily-form
/// adjustment, a missed training day. Caution yellow at 10 %, title in `cautionText`, a message and
/// two capsule buttons. Present it with `.transition(.capyHint(reduceMotion:))` so it slides in.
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
                .font(.capyCardHeading)
                .foregroundStyle(CapyTheme.cautionText)
            Text(message)
                .font(.capyLabel)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CapyTheme.space8) { buttons }
                VStack(alignment: .leading, spacing: CapyTheme.space8) { buttons }
            }
            .font(.capyLabel.weight(.heavy))
            .buttonStyle(.plain)
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CapyTheme.radiusCardRim, style: .continuous)
                .fill(CapyTheme.caution.opacity(0.10))
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: onAccept) {
            Text(acceptTitle)
                .foregroundStyle(Color.black)
                .padding(.horizontal, CapyTheme.space16)
                .frame(minHeight: CapyTheme.minTarget)
                .background(Capsule().fill(CapyTheme.caution))
        }
        Button(action: onDecline) {
            Text(declineTitle)
                .foregroundStyle(.primary)
                .padding(.horizontal, CapyTheme.space16)
                .frame(minHeight: CapyTheme.minTarget)
                .background(Capsule().fill(CapyTheme.surfaceRaised))
        }
    }
}
