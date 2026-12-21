import SwiftUI

/// Status or value tag (design language §6, issue #956) — "W4", "PR · 120 kg", "FTP 265 W",
/// "↑ steigt": 4 × 8 padding at radius 7. Without a `tint` it is neutral, `muted` on
/// `surfaceRaised`; with one, the label in `tint` on a quiet wash of it (a caution, a zone, the
/// accent text). A `success` tint reads as `successText` on `successTint`, since the plain green
/// falls under 4.5:1 on its own wash in light mode; a `caution` tint reads as `cautionText` on
/// the caution wash, since `caution` is a fill. `CapyChip` stays the label chip.
struct CapyTag: View {
    let label: String
    /// nil: the neutral tag.
    var tint: Color?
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
        .foregroundStyle(labelColor)
        .padding(.horizontal, CapyTheme.space8)
        .padding(.vertical, CapyTheme.space4)
        .background(wash, in: RoundedRectangle(cornerRadius: CapyTheme.radiusTag, style: .continuous))
    }

    /// `CapyTheme.success` is one shared color value, so comparing with it finds a success tag
    /// whichever helper picked the tint.
    private var isSuccess: Bool {
        tint == CapyTheme.success
    }

    /// `CapyTheme.caution` is a fill (zone 4): a caution tag writes its label in `cautionText`.
    private var isCaution: Bool {
        tint == CapyTheme.caution
    }

    private var labelColor: Color {
        guard let tint else { return CapyTheme.muted }
        if isSuccess { return CapyTheme.successText }
        return isCaution ? CapyTheme.cautionText : tint
    }

    private var wash: Color {
        guard let tint else { return CapyTheme.surfaceRaised }
        return isSuccess ? CapyTheme.successTint : tint.opacity(0.14)
    }
}

/// Selectable filter chip (design language §6, issue #956), the ride library's category filter
/// as a shared control: 34 pt tall (a full tap target when it `fillsWidth`), radius 10. Not
/// selected: `surface` with a hairline edge and an `ink` label; selected: a `tint` wash, the
/// label in `accentText` and semibold, no hairline.
struct CapyFilterChip: View {
    let title: String
    let isSelected: Bool
    /// Shares the row's width with its neighbours and is a full tap target tall, for a short
    /// row of scales such as Year / Month / Week.
    var fillsWidth = false
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        Button {
            // Issue #958: switching a filter or a range is felt.
            CapyHaptics.play(.toggle)
            action()
        } label: {
            Text(title)
                .font(.capyLabel)
                .fontWeight(isSelected ? .semibold : nil)
                .foregroundStyle(isSelected ? CapyTheme.accentText : CapyTheme.ink)
                // A chip is one word or two: shrink in large type instead of breaking mid-word.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, fillsWidth ? CapyTheme.space8 : 13)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: fillsWidth ? CapyTheme.minTarget : 34)
                .background(isSelected ? CapyTheme.tint : CapyTheme.surface, in: shape)
                .overlay(
                    shape.strokeBorder(
                        isSelected ? Color.clear : CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth
                    )
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// The chip shape (issue #956) for a chip-like control that isn't a `CapyFilterChip`, like the
    /// library's sort button: radius 10; selected a `tint` wash, else `surface` with a hairline.
    /// The caller colors the label (`accentText` when selected, else `ink`).
    func capyChipBackground(isSelected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        return background(isSelected ? CapyTheme.tint : CapyTheme.surface, in: shape)
            .overlay(
                shape.strokeBorder(isSelected ? Color.clear : CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth)
            )
    }

    /// The tag shape (issue #956) for a hand-built tag: `fill` at radius 7.
    func capyTagBackground(_ fill: Color = CapyTheme.surfaceRaised) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: CapyTheme.radiusTag, style: .continuous))
    }
}

/// A segmented control's shapes on the ground (issue #956), like the ride's ERG/Free switch:
/// the track at `radiusControl`, its segments concentric inside the track's 2 pt inset.
enum CapySegmented {
    static let inset: CGFloat = 2

    static var track: RoundedRectangle { CapyTheme.controlShape }

    static var segment: RoundedRectangle {
        RoundedRectangle(cornerRadius: CapyTheme.concentric(CapyTheme.radiusControl, inset: inset), style: .continuous)
    }
}
