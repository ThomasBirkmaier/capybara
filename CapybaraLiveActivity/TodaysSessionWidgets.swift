import AppIntents
import CapybaraDesignTokens
import SwiftUI
import WidgetKit

/// Issue #1093: "Today's session" as a control for the Lock Screen, Control Center and the Action
/// button. It runs `StartTodaysSessionIntent`, which opens the app on today's session and stops at
/// its start button. It shows no training data, so nothing is readable on a locked phone.
struct TodaysSessionControl: ControlWidget {
    static let kind = "CapybaraTodaysSessionControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartTodaysSessionIntent()) {
                Label("Today's session", systemImage: "play.circle")
            }
        }
        .displayName("Today's session")
        .description("Opens Capybara on today's session, ready to start.")
    }
}

/// Issue #1093: the next session on the Lock Screen, rectangular (title, day and start time) and
/// round (strength or ride). It reads the same snapshot as "This week" (`WeekTimelineProvider`);
/// a tap runs "Start today's session" through its link (`WeekSnapshot.todaysSessionURL`). Lock
/// Screen widgets draw in the system's tint, so the athlete's scheme doesn't apply here. The
/// title, day and time are privacy-sensitive: iOS hides them on a locked phone when the athlete
/// turned off widget data while locked.
struct NextSessionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WeekSnapshot.lockScreenWidgetKind, provider: WeekTimelineProvider()) { entry in
            NextSessionLockScreenView(entry: entry)
        }
        .configurationDisplayName("Next session")
        .description("Your next session. A tap opens today's session.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

private struct NextSessionLockScreenView: View {
    let entry: WeekEntry

    @Environment(\.widgetFamily) private var family
    /// `.privacy` on a locked phone with widget data off: the round widget's spoken label names
    /// no session then, as its symbol is hidden.
    @Environment(\.redactionReasons) private var redactionReasons

    private var next: WeekSnapshot.Session? {
        entry.snapshot?.nextSession(at: entry.date)
    }

    var body: some View {
        Group {
            if family == .accessoryCircular {
                circular
            } else {
                rectangular
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(WeekSnapshot.todaysSessionURL)
    }

    // MARK: - Round

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .widgetAccentable()
                .privacySensitive()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(circularLabel)
    }

    private var symbol: String {
        guard let next else { return "checkmark" }
        return next.isRide ? "bicycle" : "dumbbell.fill"
    }

    private var circularLabel: Text {
        if redactionReasons.contains(.privacy) { return Text("Next session") }
        guard let next else { return Text("Nothing planned") }
        return Text("\(next.title), \(SessionDayText.when(next, at: entry.date))")
    }

    // MARK: - Rectangular

    @ViewBuilder
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if entry.snapshot == nil {
                Text("Capybara")
                    .font(.headline)
                    .widgetAccentable()
                Text("Open Capybara to show your next session")
                    .font(.caption)
                    .lineLimit(2)
            } else if let next {
                Label {
                    SessionDayText.when(next, at: entry.date)
                } icon: {
                    Image(systemName: next.isRide ? "bicycle" : "dumbbell.fill")
                }
                .font(.caption)
                .lineLimit(1)
                .privacySensitive()
                Text(verbatim: next.title)
                    .font(.headline)
                    .lineLimit(1)
                    .widgetAccentable()
                    .privacySensitive()
            } else {
                Text("Capybara")
                    .font(.headline)
                    .widgetAccentable()
                Text("Nothing planned")
                    .font(.caption)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Today", "Tomorrow" or the weekday (`WeekSnapshot.relativeDay`), with the planned start time
/// if there is one: "Today · 18:00". Shared by both widgets.
enum SessionDayText {
    static func when(_ session: WeekSnapshot.Session, at now: Date, calendar: Calendar = .current) -> Text {
        let day = switch WeekSnapshot.relativeDay(of: session.day, at: now, calendar: calendar) {
        case .today: Text("Today")
        case .tomorrow: Text("Tomorrow")
        case .other(let date): Text(date, format: .dateTime.weekday(.abbreviated).day())
        }
        // The clock time set on the day, not minutes added to midnight, so a daylight-saving
        // changeover shows the planned time (as `PlannedStartTime` does in the app).
        guard let minute = session.startMinute,
              let time = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: session.day)
        else { return day }
        return Text("\(day) · \(Text(time, format: .dateTime.hour().minute()))")
    }
}
