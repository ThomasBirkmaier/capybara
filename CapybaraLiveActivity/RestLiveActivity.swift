import ActivityKit
import AppIntents
import CapybaraDesignTokens
import SwiftUI
import WidgetKit

/// The rest timer on the Lock Screen and in the Dynamic Island (issue #514): the time left as the
/// hero number, the exercise and set that come next small and quiet, and −15 s / +15 s / Skip. The
/// buttons run `ShortenRestIntent` / `LengthenRestIntent` / `SkipRestIntent` in the app. Once the
/// rest's end has passed (the content's stale date) it reads "Rest over" until the next set
/// starts the next rest.
///
/// Issue #962: drawn in the design language — flat, the athlete's scheme (carried in the
/// attributes; Lavender for an activity started by an older build), the countdown in SF Pro
/// Expanded.
struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            RestLockScreenView(
                state: context.state, isOver: isOver(context),
                theme: AppearanceTheme.from(raw: context.attributes.themeRawValue)
            )
        } dynamicIsland: { context in
            let over = isOver(context)
            // The Dynamic Island is always dark.
            let palette = AppearanceTheme.from(raw: context.attributes.themeRawValue).palette(.dark)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(over ? "Rest over" : "Rest")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accentText.color)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestRemainingText(state: context.state, isOver: over)
                        .font(.system(size: 30, weight: .semibold).width(.expanded).monospacedDigit())
                        .foregroundStyle(palette.ink.color)
                        .frame(maxWidth: 140, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        RestNextText(state: context.state, palette: palette)
                        if !over { RestButtons(palette: palette) }
                    }
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .foregroundStyle(palette.accentText.color)
            } compactTrailing: {
                RestRemainingText(state: context.state, isOver: over)
                    .monospacedDigit()
                    .foregroundStyle(palette.accentText.color)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: over ? "checkmark" : "timer")
                    .foregroundStyle(palette.accentText.color)
            }
        }
    }

    private func isOver(_ context: ActivityViewContext<RestActivityAttributes>) -> Bool {
        context.isStale || context.state.endsAt <= Date()
    }
}

/// The Lock Screen: "Rest" and what comes next on top, the countdown as the hero number, the
/// buttons below. Flat on the scheme's card color.
private struct RestLockScreenView: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool
    let theme: AppearanceTheme

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        // The Lock Screen gives a Live Activity at most 160 pt of height: label and next set
        // share the first row.
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(isOver ? "Rest over" : "Rest")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accentText.color)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                RestNextText(state: state, palette: palette)
            }
            RestRemainingText(state: state, isOver: isOver)
                .font(.system(size: 40, weight: .semibold).width(.expanded).monospacedDigit())
                .foregroundStyle(palette.ink.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !isOver {
                RestButtons(palette: palette)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .activityBackgroundTint(palette.surface.color)
        .activitySystemActionForegroundColor(palette.accentText.color)
    }
}

/// The countdown, or "Go" once the rest is over.
private struct RestRemainingText: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        if isOver {
            Text("Go")
        } else {
            Text(timerInterval: min(state.startedAt, state.endsAt)...state.endsAt, countsDown: true)
        }
    }
}

/// "Bench Press · Set 3 of 5 · 80 kg × 5", small and muted.
private struct RestNextText: View {
    let state: RestActivityAttributes.ContentState
    let palette: ThemePalette

    var body: some View {
        Text(verbatim: [state.exerciseName, state.nextSet].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(palette.muted.color)
            .lineLimit(1)
    }
}

private struct RestButtons: View {
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: ShortenRestIntent()) {
                Label {
                    Text(verbatim: "15")
                } icon: {
                    Image(systemName: "minus")
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityLabel(Text("15 seconds less"))
            Button(intent: LengthenRestIntent()) {
                Label {
                    Text(verbatim: "15")
                } icon: {
                    Image(systemName: "plus")
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityLabel(Text("15 seconds more"))
            Button(intent: SkipRestIntent()) {
                Text("Skip")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityLabel(Text("Skip rest"))
        }
        .buttonStyle(.bordered)
        .tint(palette.accentText.color)
        .font(.subheadline.weight(.semibold))
    }
}
