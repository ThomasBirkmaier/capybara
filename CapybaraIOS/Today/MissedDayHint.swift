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
                    .font(.capyCardHeading)
                Text(verbatim: "· \(kind)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: CapyTheme.space8) {
                hintButton("Catch up", tint: CapyTheme.caution, action: onCatchUp)
                if canSkip {
                    hintButton("Skip", tint: .secondary, action: onSkip)
                }
                if canMoveToToday {
                    hintButton("Move to today", tint: .secondary, action: onMoveToToday)
                }
            }
        }
        .padding(CapyTheme.space12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            CapyTheme.caution.opacity(0.10),
            in: RoundedRectangle(cornerRadius: CapyTheme.radiusCardRim, style: .continuous)
        )
    }

    private func hintButton(_ title: LocalizedStringKey, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .padding(.horizontal, CapyTheme.space12)
                .frame(minHeight: 32)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
    }
}
