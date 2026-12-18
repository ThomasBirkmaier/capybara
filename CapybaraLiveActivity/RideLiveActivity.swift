import ActivityKit
import CapybaraDesignTokens
import SwiftUI
import WidgetKit

/// The ride on the Lock Screen and in the Dynamic Island (issue #962): the running interval with
/// its number, the time left in it as the hero number, its target watts and the power. A free
/// ride shows its time counting up and the watts set. No heart rate (Thomas' decision). The app
/// updates it on an interval change or every few seconds (`RideActivityContent`); between
/// updates the system counts the time down by itself. Past its stale date (the app no longer
/// updates it) it shows a quiet "Open Capybara" instead of a time that froze.
struct RideLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivityAttributes.self) { context in
            RideLockScreenView(
                status: context.state, theme: AppearanceTheme.from(raw: context.attributes.themeRawValue),
                isStale: context.isStale
            )
        } dynamicIsland: { context in
            let status = context.state
            let isStale = context.isStale
            // The Dynamic Island is always dark.
            let palette = AppearanceTheme.from(raw: context.attributes.themeRawValue).palette(.dark)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if isStale {
                        RideStaleText(palette: palette)
                            .padding(.leading, 4)
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            RideHeadline(status: status)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accentText.color)
                                .lineLimit(1)
                            RideCountText(status: status)
                                .font(.caption)
                                .foregroundStyle(palette.muted.color)
                        }
                        .padding(.leading, 4)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !isStale {
                        RideTimeText(status: status)
                            .font(.system(size: 30, weight: .semibold).width(.expanded).monospacedDigit())
                            .foregroundStyle(palette.ink.color)
                            .frame(maxWidth: 140, alignment: .trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !isStale {
                        RideWattsRow(status: status, palette: palette)
                    }
                }
            } compactLeading: {
                Image(systemName: "bicycle")
                    .foregroundStyle(palette.ride.color)
            } compactTrailing: {
                if isStale {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(palette.muted.color)
                        .accessibilityLabel(Text("Open Capybara"))
                } else {
                    RideTimeText(status: status)
                        .monospacedDigit()
                        .foregroundStyle(palette.ride.color)
                        .frame(maxWidth: 56)
                }
            } minimal: {
                Image(systemName: "bicycle")
                    .foregroundStyle(palette.ride.color)
            }
        }
    }
}

/// The Lock Screen: the interval and its number on top, the time left as the hero number beside
/// the power and target, and the interval's progress as a flat bar.
private struct RideLockScreenView: View {
    let status: RideActivityStatus
    let theme: AppearanceTheme
    let isStale: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        Group {
            if isStale {
                RideStaleText(palette: palette)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                running(palette)
            }
        }
        .padding(14)
        .activityBackgroundTint(palette.surface.color)
        .activitySystemActionForegroundColor(palette.accentText.color)
    }

    private func running(_ palette: ThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                RideHeadline(status: status)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accentText.color)
                    .lineLimit(1)
                Spacer(minLength: 0)
                RideCountText(status: status)
                    .font(.subheadline)
                    .foregroundStyle(palette.muted.color)
            }
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                RideTimeText(status: status)
                    .font(.system(size: 40, weight: .semibold).width(.expanded).monospacedDigit())
                    .foregroundStyle(palette.ink.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RideWattsColumn(status: status, palette: palette)
                    .fixedSize()
            }
            if status.isRunning, let start = status.intervalStartedAt, let end = status.intervalEndsAt {
                ProgressView(timerInterval: min(start, end)...end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.linear)
                .tint(palette.ride.color)
            }
        }
    }
}

/// The quiet state once the app no longer updates the ride (its stale date passed): the bike and
/// "Open Capybara", without a time that would stand still.
private struct RideStaleText: View {
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bicycle")
                .foregroundStyle(palette.muted.color)
                .accessibilityHidden(true)
            Text("Open Capybara")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink.color)
                .lineLimit(1)
        }
    }
}

/// The interval's name, or what the ride is doing instead of one.
private struct RideHeadline: View {
    let status: RideActivityStatus

    var body: some View {
        if status.isPlanDone {
            Text("Plan done")
        } else if let name = status.intervalName, !name.isEmpty {
            if status.isRunning {
                Text(verbatim: name)
            } else {
                Text("Paused · \(name)")
            }
        } else if status.isFreeRide {
            Text(status.isRunning ? "Free ride" : "Free ride · Paused")
        } else {
            Text(status.isRunning ? "Ride" : "Paused")
        }
    }
}

/// "2 of 4", empty on a free ride.
private struct RideCountText: View {
    let status: RideActivityStatus

    var body: some View {
        if let number = status.intervalNumber, let count = status.intervalCount {
            Text("\(number) of \(count)")
                .monospacedDigit()
        }
    }
}

/// The time the ride shows: the interval counting down, a free ride counting up, or frozen while
/// paused.
private struct RideTimeText: View {
    let status: RideActivityStatus

    var body: some View {
        if status.isPlanDone {
            Text(verbatim: ActivityTime.text(0))
        } else if let start = status.intervalStartedAt, let end = status.intervalEndsAt {
            Text(timerInterval: min(start, end)...end, countsDown: true)
        } else if let remaining = status.remainingWhilePaused {
            Text(verbatim: ActivityTime.text(remaining))
        } else if let started = status.rideStartedAt {
            Text(timerInterval: started...Date.distantFuture, countsDown: false)
        } else {
            Text(verbatim: ActivityTime.text(status.elapsedWhilePaused ?? 0))
        }
    }
}

/// The power, loud, over its target, quiet.
private struct RideWattsColumn: View {
    let status: RideActivityStatus
    let palette: ThemePalette

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            RidePowerText(watts: status.powerWatts, palette: palette)
                .font(.title2.weight(.semibold).monospacedDigit())
            if let target = status.targetWatts {
                Text("Target \(target) W")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(palette.muted.color)
            }
        }
    }
}

/// The expanded Dynamic Island's bottom row: power and target side by side.
private struct RideWattsRow: View {
    let status: RideActivityStatus
    let palette: ThemePalette

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            RidePowerText(watts: status.powerWatts, palette: palette)
                .font(.title3.weight(.semibold).monospacedDigit())
            Spacer(minLength: 0)
            if let target = status.targetWatts {
                Text("Target \(target) W")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(palette.muted.color)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// "195 W" with the unit small and grey, or "– W" without a value.
private struct RidePowerText: View {
    let watts: Int?
    let palette: ThemePalette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(verbatim: watts.map { "\($0)" } ?? "–")
                .foregroundStyle(palette.ink.color)
            Text(verbatim: "W")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.muted.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(watts.map { Text("Power \($0) watts") } ?? Text("No power"))
    }
}
