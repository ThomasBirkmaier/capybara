import SwiftUI

/// The **primary action** capsule (§2.6): signature gradient, one per screen.
/// Two shapes: the default content-hugging pill (the pill claims its width, flexible neighbours
/// give way) and a full-width `expands` variant for a sheet's single primary action
/// (`SetLogSheet`'s Confirm). `systemImage` is optional — nil renders a bare title for primaries
/// that read as one word like "Confirm".
struct GradientPillButton: View {
    let title: LocalizedStringKey
    /// Optional leading icon. nil renders just the title (a bare `Text`).
    var systemImage: String?
    /// Full-width mode: the pill stretches to fill its container (drops content-hugging) and uses
    /// the taller Confirm-style vertical padding instead of the hugging pill's `minTarget` floor.
    var expands = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            content
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, CapyTheme.space20)
                .padding(.vertical, expands ? CapyTheme.space16 : CapyTheme.space8)
                .frame(
                    maxWidth: expands ? .infinity : nil,
                    minHeight: expands ? nil : CapyTheme.minTarget
                )
                .background(CapyTheme.gradient, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if let systemImage {
            pillLabel(Label(title, systemImage: systemImage))
        } else {
            pillLabel(Text(title))
        }
    }

    /// The hugging pill never wraps or hyphenates (`lineLimit(1)` + `fixedSize`); the expanding
    /// variant must fill instead, so it drops both.
    @ViewBuilder
    private func pillLabel(_ label: some View) -> some View {
        if expands {
            label
        } else {
            label
                .lineLimit(1)
                .fixedSize()
        }
    }
}
