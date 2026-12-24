import SwiftUI

/// The **primary action** (design language §6, issue #956): the filigree button, one per screen.
/// A `tint` wash with the label in `accentText`, 46 pt tall, radius 12 on the ground and 10
/// inside a card (`capyInsideCard`), so its corners stay concentric with the card's. Two
/// widths: the default content-hugging button (it claims its width, flexible neighbours give
/// way) and a full-width `expands` variant for a screen's or sheet's single primary action
/// (`SetLogSheet`'s Confirm). `systemImage` is optional — nil renders a bare title for
/// primaries that read as one word like "Confirm". `role: .destructive` turns it red;
/// disabled, it greys out. `isFilled` gives it the full `accent` fill with `onAccent`, the rare
/// spot that needs more weight (§6): the one button at the foot of a live strength session.
struct PrimaryTintButton: View {
    let title: LocalizedStringKey
    /// Optional leading icon. nil renders just the title (a bare `Text`).
    var systemImage: String?
    /// Full-width mode: the button stretches to fill its container (drops content-hugging).
    var expands = false
    /// `.destructive` draws the label in `destructive` on a red wash.
    var role: ButtonRole?
    /// The full `accent` fill with `onAccent` instead of the `tint` wash (issue #1095).
    var isFilled = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            content
                .font(.callout.weight(.semibold))
        }
        .buttonStyle(PrimaryTintButtonStyle(
            expands: expands, isDestructive: role == .destructive, isFilled: isFilled
        ))
    }

    @ViewBuilder
    private var content: some View {
        if let systemImage {
            sized(Label(title, systemImage: systemImage))
        } else {
            sized(Text(title))
        }
    }

    /// The hugging button never wraps or hyphenates (`lineLimit(1)` + `fixedSize`); the expanding
    /// variant must fill instead, so it drops both.
    @ViewBuilder
    private func sized(_ label: some View) -> some View {
        if expands {
            label
                .multilineTextAlignment(.center)
        } else {
            label
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// The look of `PrimaryTintButton`, for a `Button` whose label is more than a title and a symbol
/// (and for `CapyEmptyState`'s button). The caller sets the label's font.
struct PrimaryTintButtonStyle: ButtonStyle {
    /// Fills its container's width instead of hugging the label.
    var expands = false
    var isDestructive = false
    /// The full `accent` fill with `onAccent` (issue #1095).
    var isFilled = false
    /// A corner radius other than the default 12 on the ground / 10 inside a card, for a button
    /// whose container has its own radius. nil keeps the default.
    var radius: CGFloat?

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.capyInsideCard) private var insideCard

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .padding(.horizontal, CapyTheme.space20)
            .padding(.vertical, CapyTheme.space8)
            .frame(maxWidth: expands ? .infinity : nil, minHeight: CapyTheme.primaryButtonHeight)
            .background(fill, in: shape)
            .contentShape(shape)
            // Issue #1092: the button gives way like a key instead of only fading.
            .capyPressed(configuration.isPressed)
    }

    /// Radius 12 on the ground, 10 inside a card, so its corners stay concentric with the card's.
    private var shape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: radius ?? (insideCard ? CapyTheme.radiusControlInCard : CapyTheme.radiusControlFiligree),
            style: .continuous
        )
    }

    private var foreground: Color {
        if !isEnabled { return CapyTheme.muted }
        if isDestructive { return CapyTheme.destructive }
        return isFilled ? CapyTheme.onAccent : CapyTheme.accentText
    }

    private var fill: Color {
        if !isEnabled { return CapyTheme.surfaceRaised }
        if isDestructive { return CapyTheme.destructive.opacity(0.12) }
        return isFilled ? CapyTheme.accent : CapyTheme.tint
    }
}
