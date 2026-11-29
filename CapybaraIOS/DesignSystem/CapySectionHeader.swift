import SwiftUI

/// A section title on a tab root, with an optional "All ›"-style link on the right — the Ride
/// tab's "Library" and "Recent rides", and the Plan tab's sections (issue #580).
struct CapySectionHeader: View {
    let title: String
    var link: String?
    var action: () -> Void = {}

    var body: some View {
        HStack {
            Text(title)
                .font(.capyCardTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let link {
                Button(action: action) {
                    HStack(spacing: 2) {
                        Text(link)
                        Image(systemName: "chevron.right")
                    }
                    .font(.capyCaption.weight(.semibold))
                    .foregroundStyle(CapyTheme.accent)
                    // A 44 pt target around the small link without making the header taller.
                    .padding(.vertical, CapyTheme.space12)
                    .padding(.leading, CapyTheme.space16)
                    .contentShape(Rectangle())
                    .padding(.vertical, -CapyTheme.space12)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

extension View {
    /// The card behind one row on a tab root, like a ride in "Recent rides" (issue #580): card
    /// padding sideways, 12 pt up and down, on a `radiusControl` rounded `surface`.
    func capyRowCard() -> some View {
        padding(.horizontal, CapyTheme.cardPadding)
            .padding(.vertical, CapyTheme.space12)
            .background(RoundedRectangle(cornerRadius: CapyTheme.radiusControl, style: .continuous)
                .fill(CapyTheme.surface))
            .contentShape(Rectangle())
    }
}
