import SwiftUI

/// The **secondary action** capsule (§2.6): quiet tinted fill and tinted label, subordinate
/// to the one gradient primary on the screen. A muted `tint` (e.g. `.secondary`) keeps an
/// escape hatch from competing for attention. Currently unreferenced — the session header
/// moved to icon circles (#176); this stays as the control vocabulary for text-labeled
/// secondaries in the Phase-4 screens.
struct TintedPillButton: View {
    let title: LocalizedStringKey
    var systemImage: String?
    var tint: Color = CapyTheme.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            label
                .font(.headline)
                // A capsule label never wraps or hyphenates — the pill claims its width and
                // flexible neighbours give way instead.
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(tint)
                .padding(.horizontal, CapyTheme.space20)
                .padding(.vertical, CapyTheme.space8)
                .frame(minHeight: CapyTheme.minTarget)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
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
