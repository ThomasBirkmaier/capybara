import SwiftUI
import CapybaraTraining

/// The calm note above today's session for a planned day that has passed (issue #512): "Mon
/// 14 Dec missed · Strength" with Catch up, Skip and (when nothing of its kind lies in between)
/// Move to today. Only a hint: it locks nothing, and today's session stays the main card. Two or
/// more missed days share one card instead (`MissedSessionsCard`, issue #1099).
struct MissedDayHint: View {
    let day: TrainingDay
    let canMoveToToday: Bool
    let onCatchUp: () -> Void
    /// Skips at once, without a question: Today offers "Undo" for a moment (issue #1099).
    let onSkip: () -> Void
    let onMoveToToday: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                MissedMark()
                CapyAdaptiveStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8, stackedSpacing: 2) {
                    // Issue #1099: the date, not only the weekday, so a day of last week reads right.
                    Text("\(DayPageHeader<EmptyView>.dateLine(day.date)) missed")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                    Text(verbatim: (dynamicTypeSize.isAccessibilitySize ? "" : "· ") + MissedSessions.kind(of: day))
                        .font(.capyRowSubtitle)
                        .foregroundStyle(CapyTheme.muted)
                        .capySingleLine()
                }
            }
            .accessibilityElement(children: .combine)
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                MissedHintButton(title: "Catch up", isAccept: true, action: onCatchUp)
                // A ride under way skips from its own screen, which asks first.
                if day.skipsFromToday {
                    MissedHintButton(title: "Skip", isAccept: false, action: onSkip)
                }
                if canMoveToToday {
                    MissedHintButton(title: "Move to today", isAccept: false, action: onMoveToToday)
                }
            }
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.caution.opacity(0.10))
    }
}

/// Two or more missed days in one card (issue #1099): "3 sessions missed" with "Skip all", then
/// one row per day with its kind and date, oldest first. A row opens the day's preview, which
/// offers "Catch up" and "Move to today"; "Skip all" leaves out a ride already under way and asks
/// nothing, since Today offers "Undo" for a moment.
struct MissedSessionsCard: View {
    let days: [TrainingDay]
    let onOpen: (TrainingDay) -> Void
    let onSkipAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CapyTheme.space8) {
            CapyAdaptiveStack(spacing: CapyTheme.space8) {
                HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                    MissedMark()
                    Text("\(days.count) sessions missed")
                        .font(.capyCardTitle)
                        .foregroundStyle(CapyTheme.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                if days.contains(where: \.skipsFromToday) {
                    MissedHintButton(title: "Skip all", isAccept: false, action: onSkipAll)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    if index > 0 {
                        Rectangle()
                            .fill(CapyTheme.separator)
                            .frame(height: CapyTheme.hairlineWidth)
                            .accessibilityHidden(true)
                    }
                    row(day)
                }
            }
        }
        .padding(CapyTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.caution.opacity(0.10))
    }

    private func row(_ day: TrainingDay) -> some View {
        Button {
            onOpen(day)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8) {
                CapyAdaptiveStack(alignment: .firstTextBaseline, spacing: CapyTheme.space8, stackedSpacing: 2) {
                    Text(verbatim: MissedSessions.kind(of: day))
                        .font(.capyRowTitle)
                        .foregroundStyle(CapyTheme.ink)
                        .capySingleLine()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: DayPageHeader<EmptyView>.dateLine(day.date))
                        .font(.capyRowSubtitle)
                        .monospacedDigit()
                        .foregroundStyle(CapyTheme.muted)
                        .lineLimit(1)
                }
                CapyRowChevron()
            }
            .frame(minHeight: CapyTheme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.capyPress)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Shows the session"))
    }
}

/// What Today shows for a moment after a skip from it (issue #1099): "2 sessions skipped" and
/// "Undo", which puts the days back as they were. It leaves by itself after a few seconds.
struct MissedSkipUndoBar: View {
    let count: Int
    let onUndo: () -> Void

    private var text: String {
        count == 1 ? String(localized: "Session skipped") : String(localized: "\(count) sessions skipped")
    }

    var body: some View {
        HStack(spacing: CapyTheme.space8) {
            Image(systemName: "forward.end")
                .foregroundStyle(CapyTheme.muted)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.capyRowTitle)
                .foregroundStyle(CapyTheme.ink)
            Spacer(minLength: CapyTheme.space8)
            Button(action: onUndo) {
                Text("Undo")
                    .font(.capyRowTitle.weight(.semibold))
                    .foregroundStyle(CapyTheme.accentText)
                    .padding(.leading, CapyTheme.space16)
                    .frame(minHeight: CapyTheme.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.capyPress)
        }
        .padding(.horizontal, CapyTheme.cardPadding)
        .padding(.vertical, CapyTheme.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capyCardBackground(CapyTheme.surface)
        .onAppear {
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

/// The missed day's names, shared by the hint, the card and its rows.
enum MissedSessions {
    /// "Strength", or the ride's name.
    static func kind(of day: TrainingDay) -> String {
        day.isCycling ? day.rideTitle : String(localized: "Strength")
    }
}

/// The caution mark at the start of a missed note.
private struct MissedMark: View {
    var body: some View {
        Image(systemName: "exclamationmark.circle")
            .foregroundStyle(CapyTheme.cautionText)
            .accessibilityHidden(true)
    }
}

/// The hint band's two button looks: the one way forward in `cautionText` on a caution wash
/// (no louder than the screen's primary), the others ink on `surface` with a hairline, all in
/// the in-card shape (radius 10).
private struct MissedHintButton: View {
    let title: LocalizedStringKey
    let isAccept: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CapyTheme.radiusControlInCard, style: .continuous)
        Button(action: action) {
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
        .buttonStyle(.capyPress)
        .frame(minHeight: CapyTheme.minTarget)
        .contentShape(Rectangle())
    }
}
