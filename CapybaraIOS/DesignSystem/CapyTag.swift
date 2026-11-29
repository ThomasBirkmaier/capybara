import SwiftUI

/// Ride-style status or value tag (issue #525): a capsule with heavy rounded caption text in
/// `tint` on 16 % of `tint` — "W4", "PR · 120 kg", "FTP 265 W", "↑ steigt". `CapyChip` stays the
/// neutral grey label chip.
struct CapyTag: View {
    let label: String
    var tint: Color = CapyTheme.accent
    /// Optional leading status dot ("3 gekoppelt").
    var dot: Color?

    var body: some View {
        HStack(spacing: CapyTheme.space4) {
            if let dot {
                Circle()
                    .fill(dot)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text(label)
                .lineLimit(1)
        }
        .font(.capyTag)
        .foregroundStyle(tint)
        .padding(.horizontal, CapyTheme.space8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.16)))
    }
}

/// Selectable filter chip (issue #525), the ride library's category filter as a shared
/// control: capsule, accent label on 24 % accent when selected, secondary on `surface` when not.
struct CapyFilterChip: View {
    let title: String
    let isSelected: Bool
    /// Shares the row's width with its neighbours and is a full tap target tall, for a short
    /// row of scales such as Year / Month / Week.
    var fillsWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.capyLabel)
                .foregroundStyle(isSelected ? CapyTheme.accent : .secondary)
                // A chip is one word or two: shrink in large type instead of breaking mid-word.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, fillsWidth ? CapyTheme.space8 : CapyTheme.space12)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: fillsWidth ? CapyTheme.minTarget : 32)
                .background(Capsule().fill(isSelected ? CapyTheme.accent.opacity(0.24) : CapyTheme.surface))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
