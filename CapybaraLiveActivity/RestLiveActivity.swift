import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The rest timer on the Lock Screen and in the Dynamic Island (issue #514): the exercise and
/// set that come next, the time left, and −15 s / +15 s / Skip. The buttons run
/// `ShortenRestIntent` / `LengthenRestIntent` / `SkipRestIntent` in the app. Once the rest's end has passed (the
/// content's stale date) it reads "Rest over" until the next set starts the next rest.
struct RestLiveActivity: Widget {
    /// CapyPurple (dark appearance), the app's accent; the extension has no asset catalog.
    static let accent = Color(red: 0x8D / 255, green: 0x7E / 255, blue: 0xFF / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            LockScreenView(state: context.state, isOver: isOver(context))
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(Self.accent)
        } dynamicIsland: { context in
            let over = isOver(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Rest", systemImage: "timer")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Self.accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RemainingText(state: context.state, isOver: over)
                        .font(.title3.weight(.bold).monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        NextSetText(state: context.state)
                        if !over { RestButtons() }
                    }
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .foregroundStyle(Self.accent)
            } compactTrailing: {
                RemainingText(state: context.state, isOver: over)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: over ? "checkmark" : "timer")
                    .foregroundStyle(Self.accent)
            }
        }
    }

    private func isOver(_ context: ActivityViewContext<RestActivityAttributes>) -> Bool {
        context.isStale || context.state.endsAt <= Date()
    }
}

private struct LockScreenView: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(isOver ? "Rest over" : "Rest", systemImage: "timer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RestLiveActivity.accent)
                Spacer(minLength: 0)
                RemainingText(state: state, isOver: isOver)
                    .font(.title.weight(.bold).monospacedDigit())
            }
            NextSetText(state: state)
            if !isOver {
                RestButtons()
            }
        }
    }
}

/// The countdown, or "Go" once the rest is over.
private struct RemainingText: View {
    let state: RestActivityAttributes.ContentState
    let isOver: Bool

    var body: some View {
        if isOver {
            Text("Go")
        } else {
            Text(timerInterval: state.startedAt...max(state.startedAt, state.endsAt), countsDown: true)
                .multilineTextAlignment(.trailing)
        }
    }
}

private struct NextSetText: View {
    let state: RestActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.exerciseName)
                .font(.headline)
                .lineLimit(1)
            Text(state.nextSet)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct RestButtons: View {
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
        .tint(RestLiveActivity.accent)
        .font(.subheadline.weight(.semibold))
    }
}
