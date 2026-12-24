import SwiftUI

/// The **secondary action** (design language §6, issue #956): the primary button's shape and
/// size (`PrimaryTintButton`: radius 12, 10 inside a card, 46 pt tall, 16 pt semibold), on a quiet
/// `surfaceRaised` fill with its label in `tint` (`accentText` by default), so it never competes
/// with the one primary on the screen. A muted `tint` (e.g. `.secondary`) keeps an escape hatch
/// quieter still.
struct TintedPillButton: View {
    let title: LocalizedStringKey
    var systemImage: String?
    var tint: Color = CapyTheme.accentText
    let action: () -> Void

    @Environment(\.capyInsideCard) private var insideCard
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: insideCard ? CapyTheme.radiusControlInCard : CapyTheme.radiusControlFiligree,
            style: .continuous
        )
        Button(action: action) {
            label
                .font(.callout.weight(.semibold))
                // The label never wraps or hyphenates — the button claims its width and
                // flexible neighbours give way instead.
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isEnabled ? tint : CapyTheme.muted)
                .padding(.horizontal, CapyTheme.space20)
                .padding(.vertical, CapyTheme.space8)
                .frame(minHeight: CapyTheme.primaryButtonHeight)
                .background(CapyTheme.surfaceRaised, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.capyPress)
    }

    @ViewBuilder
    private var label: some View {
        if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }
}
