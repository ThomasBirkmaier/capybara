import SwiftUI

/// Status or value tag (design language §6, issue #956) — "W4", "PR · 120 kg", "FTP 265 W",
/// "↑ steigt": 4 × 8 padding at radius 7. Without a `tint` it is neutral, `muted` on
/// `surfaceRaised`; with one, the label in `tint` on a quiet wash of it (a caution, a zone, the
/// accent text). A `success` tint reads as `successText` on `successTint`, since the plain green
/// falls under 4.5:1 on its own wash in light mode; a `caution` tint reads as `cautionText` on
/// the caution wash, since `caution` is a fill. A `fill` (a zone color, `destructive`) reads as
/// `ink` on that color at 22 %, since those colors fall under 4.5:1 as text on their own wash in
/// light mode. `CapyChip` stays the label chip.
struct CapyTag: View {
    let label: String
    /// nil: the neutral tag.
    var tint: Color?
    /// Optional leading status dot ("3 gekoppelt").
    var dot: Color?
    /// A fill color that isn't a text color (a zone, `destructive`): the label stays `ink`.
    var fill: Color?

    var body: some View {
        HStack(spacing: CapyTheme.space4) {
            if let dot {
                Circle()
                    .fill(dot)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text(label)
                .capySingleLine(wrapsTo: 2)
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
        if fill != nil { return CapyTheme.ink }
        guard let tint else { return CapyTheme.muted }
        if isSuccess { return CapyTheme.successText }
        return isCaution ? CapyTheme.cautionText : tint
    }

    private var wash: Color {
        if let fill { return fill.opacity(0.22) }
        guard let tint else { return CapyTheme.surfaceRaised }
        return isSuccess ? CapyTheme.successTint : tint.opacity(0.14)
    }
}

/// Selectable filter chip (design language §6, issue #956), the ride library's category filter
/// as a shared control: 34 pt tall (a full tap target when it `fillsWidth`), radius 10. Not
/// selected: `surface` with a hairline edge and an `ink` label; selected: a `tint` wash, the
/// label in `accentText` and semibold, no hairline. A chip for a chart's line (`lineColor`)
/// shows that line's color as a dot instead, on `surfaceRaised` with an `ink` label.
struct CapyFilterChip: View {
    let title: String
    let isSelected: Bool
    /// Shares the row's width with its neighbours and is a full tap target tall, for a short
    /// row of scales such as Year / Month / Week.
    var fillsWidth = false
    /// Issue #1094: a chip that switches a line of a chart on carries that line's color as a dot
    /// while it is on, on a neutral raised fill instead of the accent wash.
    var lineColor: Color?
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusChip, style: .continuous)
        Button {
            // Issue #958: switching a filter or a range is felt.
            CapyHaptics.play(.toggle)
            action()
        } label: {
            HStack(spacing: 6) {
                if isSelected, let lineColor {
                    Circle()
                        .fill(lineColor)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.capyLabel)
                    .fontWeight(isSelected ? .semibold : nil)
                    .foregroundStyle(isSelected && lineColor == nil ? CapyTheme.accentText : CapyTheme.ink)
                    // A chip is one word or two: shrink in large type instead of breaking mid-word.
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, fillsWidth ? CapyTheme.space8 : 13)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: fillsWidth ? CapyTheme.minTarget : 34)
            .background(selectedFill, in: shape)
            .overlay(
                shape.strokeBorder(
                    isSelected ? Color.clear : CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.capyPress)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var selectedFill: Color {
        guard isSelected else { return CapyTheme.surface }
        return lineColor == nil ? CapyTheme.tint : CapyTheme.surfaceRaised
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
