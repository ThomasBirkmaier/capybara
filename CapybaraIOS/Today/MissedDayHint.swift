import SwiftUI
import CapybaraTraining

/// The calm note above today's session for a planned day that has passed (issue #512): "Mon
/// missed · Strength" with Catch up, Skip and (when nothing of its kind lies in between) Move to
/// today. Only a hint: it locks nothing, and today's session stays the main card.
struct MissedDayHint: View {
    let day: TrainingDay
    let canMoveToToday: Bool
    /// False for a ride already under way, whose recording a skip would strand.
    let canSkip: Bool
    let onCatchUp: () -> Void
    let onSkip: () -> Void
    let onMoveToToday: () -> Void

    private var kind: String {
        if day.isCycling {
            return day.rideName.isEmpty ? String(localized: "Ride") : day.rideName
        }
        return String(localized: "Strength")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(spacing: CapyTheme.space8) {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(CapyTheme.cautionText)
                    .accessibilityHidden(true)
                Text("\(day.date.formatted(.dateTime.weekday(.abbreviated))) missed")
                    .font(.capyCardTitle)
                    .foregroundStyle(CapyTheme.ink)
                Text(verbatim: "· \(kind)")
                    .font(.capyRowSubtitle)
                    .foregroundStyle(CapyTheme.muted)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: CapyTheme.space8) {
                hintButton("Catch up", isAccept: true, action: onCatchUp)
                if canSkip {
                    hintButton("Skip", isAccept: false, action: onSkip)
                }
                if canMoveToToday {
                    hintButton("Move to today", isAccept: false, action: onMoveToToday)
                }
            }
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.caution.opacity(0.10))
    }

    /// The hint band's two button looks: the one way forward in `cautionText` on a caution wash
    /// (no louder than the screen's primary), the others ink on `surface` with a hairline, all in
    /// the in-card shape (radius 10).
    private func hintButton(_ title: LocalizedStringKey, isAccept: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(.capyCaption.weight(.semibold))
                .foregroundStyle(isAccept ? CapyTheme.cautionText : CapyTheme.ink)
                .lineLimit(1)
                .padding(.horizontal, CapyTheme.space12)
                .frame(minHeight: 32)
                .background(isAccept ? CapyTheme.caution.opacity(0.14) : CapyTheme.surface, in: shape)
                .overlay(
                    shape.strokeBorder(isAccept ? Color.clear : CapyTheme.hairline, lineWidth: CapyTheme.hairlineWidth)
                )
        }
        .buttonStyle(.plain)
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
    }
}
