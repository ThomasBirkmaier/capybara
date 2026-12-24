import SwiftUI
import CapybaraTraining

/// The live strength session's clock in the middle of its navigation bar (issue #1095), as the
/// ride carries its time there: tabular digits with the recording dot that pulses while the
/// stopwatch runs (design language §8, the one ambient exception). Display only. The idle cap
/// (issue #352) is checked by the screen's own once-a-second task, not by this view, so a bar
/// that drops the item when space is short never stops it.
struct SessionClock: View {
    /// The day's stopwatch state, `nil` before the start. Paused-but-present still shows its time.
    let state: ActiveWorkoutState?
    /// The day's latest `LoggedSet.completedAt`, the idle-cap anchor (issue #352), so the digits
    /// freeze at the cap instead of counting the dead time after the last set.
    let lastActivity: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: CapyTheme.space8) {
                // The live dot in `accentText`, a resting one `faint` (design language §2.1).
                Circle()
                    .fill(isTicking ? CapyTheme.accentText : CapyTheme.faint)
                    .frame(width: 7, height: 7)
                    .capyPulse(isTicking, color: CapyTheme.accentText)
                    .accessibilityHidden(true)
                Text(elapsedText(now: context.date))
                    .font(.system(.title3, weight: .semibold).monospacedDigit())
                    .foregroundStyle(state == nil ? CapyTheme.muted : CapyTheme.ink)
                    .lineLimit(1)
            }
            // The navigation bar doesn't reflow: past this size the time would be cut off.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Training time"))
            .accessibilityValue(elapsedText(now: context.date))
        }
    }

    /// Whether the live dot pulses: a running stopwatch. An idle-capped session still reads as
    /// running here; its digits freeze through `elapsedText`.
    private var isTicking: Bool {
        state?.isRunning ?? false
    }

    /// Issue #352: reads through `IdleSessionNormalizer` rather than the raw `state`, so a session
    /// gone idle past the threshold freezes here instead of ticking on with dead time.
    private func elapsedText(now: Date) -> String {
        guard let state else { return "–:––" }
        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: lastActivity, now: now
        ) ?? state
        return IOSFormat.stopwatch(normalized.elapsed(at: now))
    }
}
