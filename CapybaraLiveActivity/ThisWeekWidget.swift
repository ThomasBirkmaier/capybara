import CapybaraDesignTokens
import SwiftUI
import WidgetKit

/// "This week" on the home screen (issue #962), small and medium: the seven days of the week as
/// fine circles like the week strip — done a full disc, still to do a ring, today's weekday in
/// a small ink circle — and the next session below. A tap opens Today. It reads only the
/// snapshot the app writes into their shared App Group container (`WeekSnapshotFile`); nothing
/// goes over the network.
struct ThisWeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WeekSnapshot.widgetKind, provider: WeekTimelineProvider()) { entry in
            ThisWeekView(entry: entry)
        }
        .configurationDisplayName("This week")
        .description("Your week's sessions and the next one.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// One moment of the widget: the snapshot as read, drawn as of `date`.
nonisolated struct WeekEntry: TimelineEntry {
    let date: Date
    /// nil until the app has written one.
    let snapshot: WeekSnapshot?
}

/// Reads the snapshot and plans an entry now and at each of the next seven midnights, so today
/// and the week move on without the app; the app reloads the timeline whenever the week changes.
nonisolated struct WeekTimelineProvider: TimelineProvider {
    /// Midnights planned ahead; after them WidgetKit asks again.
    private static let midnightsAhead = 7

    func placeholder(in context: Context) -> WeekEntry {
        WeekEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (WeekEntry) -> Void) {
        completion(WeekEntry(date: Date(), snapshot: Self.readSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekEntry>) -> Void) {
        let now = Date()
        let snapshot = Self.readSnapshot()
        var entries = [WeekEntry(date: now, snapshot: snapshot)]
        var moment = now
        for _ in 0..<Self.midnightsAhead {
            moment = WeekSnapshot.nextMidnight(after: moment)
            entries.append(WeekEntry(date: moment, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private static func readSnapshot() -> WeekSnapshot? {
        WeekSnapshotFile.sharedDirectory().flatMap(WeekSnapshotFile.read(from:))
    }
}

private struct ThisWeekView: View {
    let entry: WeekEntry

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetFamily) private var family

    private var palette: ThemePalette {
        (entry.snapshot?.theme ?? .defaultTheme).palette(for: colorScheme)
    }

    private var days: [WeekSnapshot.Day] {
        if let snapshot = entry.snapshot { return snapshot.week(at: entry.date) }
        // No snapshot yet: an empty week.
        return WeekSnapshot(themeRawValue: nil, weekStart: entry.date, sessions: []).week(at: entry.date)
    }

    var body: some View {
        let isMedium = family == .systemMedium
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink.color)
                Spacer(minLength: 0)
                if isMedium {
                    Text(entry.date, format: .dateTime.day().month(.abbreviated))
                        .font(.footnote)
                        .foregroundStyle(palette.muted.color)
                }
            }
            Spacer(minLength: 8)
            WeekStripView(days: days, palette: palette, circle: isMedium ? 28 : 15, showsSymbols: isMedium)
            Spacer(minLength: 8)
            NextSessionView(entry: entry, palette: palette)
        }
        .containerBackground(palette.surface.color, for: .widget)
        .widgetURL(WeekSnapshot.todayURL)
    }
}

/// The seven days, Monday first: the weekday's letter over one fine circle per day.
private struct WeekStripView: View {
    let days: [WeekSnapshot.Day]
    let palette: ThemePalette
    let circle: CGFloat
    let showsSymbols: Bool

    @Environment(\.widgetRenderingMode) private var renderingMode

    private static let letters: [String] = {
        let symbols = Calendar.current.veryShortWeekdaySymbols   // Sunday first
        guard symbols.count == 7 else { return Array(repeating: "", count: 7) }
        return (0..<7).map { symbols[($0 + 1) % 7] }
    }()

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.weekday) { day in
                VStack(spacing: showsSymbols ? 6 : 4) {
                    weekdayLetter(day)
                    DayMarkView(mark: day.mark, palette: palette, size: circle, showsSymbol: showsSymbols)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(
                    "\(Text(day.date, format: .dateTime.weekday(.wide))), \(Self.markLabel(day.mark))"
                ))
            }
        }
    }

    /// Today's letter stands in a small `ink` circle in the ground's color.
    @ViewBuilder
    private func weekdayLetter(_ day: WeekSnapshot.Day) -> some View {
        let letter = Self.letters.indices.contains(day.weekday) ? Self.letters[day.weekday] : ""
        let size: CGFloat = showsSymbols ? 18 : 15
        if day.isToday {
            Text(verbatim: letter)
                .font(.system(size: showsSymbols ? 11 : 9, weight: .semibold))
                .foregroundStyle(renderingMode == .fullColor ? palette.surface.color : palette.ink.color)
                .frame(width: size, height: size)
                // Review CR13: a light disc where the system paints every view white.
                .background(Circle().fill(palette.ink.color.opacity(renderingMode == .fullColor ? 1 : 0.3)))
        } else {
            Text(verbatim: letter)
                .font(.system(size: showsSymbols ? 11 : 9, weight: .medium))
                .foregroundStyle(palette.muted.color)
                .frame(width: size, height: size)
        }
    }

    private static func markLabel(_ mark: WeekSnapshot.Mark) -> Text {
        switch mark {
        case .rest: Text("rest day")
        case .planned(let isRide): Text(isRide ? "ride planned" : "strength planned")
        case .missed(let isRide): Text(isRide ? "ride missed" : "strength missed")
        case .done(let isRide): Text(isRide ? "ride done" : "strength done")
        case .skipped(let isRide): Text(isRide ? "ride skipped" : "strength skipped")
        }
    }
}

/// One day's circle, drawn like the app's week strip (`CapyWeekMark`, design language §6): done =
/// a full disc in the data color with the symbol in `surface` (#1068); still to do = a
/// 1.25 pt ring at 55 % with the symbol in the full color; missed = a caution wash and ring with
/// the symbol in the caution text color; skipped = a `faint` ring with a cross; no session = a
/// 3 pt `faint` dot.
private struct DayMarkView: View {
    let mark: WeekSnapshot.Mark
    let palette: ThemePalette
    let size: CGFloat
    let showsSymbol: Bool

    @Environment(\.colorScheme) private var colorScheme
    /// Review CR13: on a tinted or clear Home Screen the system keeps only each view's opacity, so
    /// a full disc would swallow its symbol; there the disc is light.
    @Environment(\.widgetRenderingMode) private var renderingMode

    /// Caution is a fixed color (zone 4 as the wash, the caution text color for the symbol).
    private var fixed: FixedPalette {
        FixedPalette.palette(for: colorScheme == .dark ? .dark : .light)
    }

    var body: some View {
        ZStack {
            switch mark {
            case .rest:
                Circle()
                    .fill(palette.faint.color)
                    .frame(width: 3, height: 3)
            case .done(let isRide):
                let color = dataColor(isRide)
                // Issue #1068: a full disc, so done stands apart from the planned ring.
                if renderingMode == .fullColor {
                    Circle().fill(color)
                    if showsSymbol { symbol(isRide).foregroundStyle(palette.surface.color) }
                } else {
                    Circle().fill(color.opacity(0.3))
                    if showsSymbol { symbol(isRide).foregroundStyle(color) }
                }
            case .planned(let isRide):
                let color = dataColor(isRide)
                Circle().strokeBorder(color.opacity(0.55), lineWidth: 1.25)
                if showsSymbol { symbol(isRide).foregroundStyle(color) }
            case .missed(let isRide):
                let caution = fixed.zone(4).color
                Circle().fill(caution.opacity(0.14))
                Circle().strokeBorder(caution.opacity(0.7), lineWidth: 1.25)
                if showsSymbol { symbol(isRide).foregroundStyle(fixed.caution.color) }
            case .skipped:
                Circle().strokeBorder(palette.faint.color, lineWidth: 1.25)
                if showsSymbol {
                    Image(systemName: "xmark")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(palette.muted.color)
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func dataColor(_ isRide: Bool) -> Color {
        (isRide ? palette.ride : palette.strength).color
    }

    private func symbol(_ isRide: Bool) -> some View {
        Image(systemName: isRide ? "bicycle" : "dumbbell.fill")
            .font(.system(size: size * 0.42, weight: .semibold))
    }
}

/// "Next" and the session's title and when, or what to do without one.
private struct NextSessionView: View {
    let entry: WeekEntry
    let palette: ThemePalette

    var body: some View {
        if let snapshot = entry.snapshot {
            if let next = snapshot.nextSession(at: entry.date) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: next.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink.color)
                        .lineLimit(1)
                    SessionDayText.when(next, at: entry.date)
                        .font(.footnote)
                        .foregroundStyle(palette.muted.color)
                        .lineLimit(1)
                }
            } else {
                Text("Nothing planned")
                    .font(.footnote)
                    .foregroundStyle(palette.muted.color)
            }
        } else {
            Text("Open Capybara to show your week")
                .font(.footnote)
                .foregroundStyle(palette.muted.color)
                .lineLimit(2)
        }
    }
}
