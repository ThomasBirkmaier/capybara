import Foundation

/// What the "This week" home-screen widget shows (issue #962): the sessions of the running block
/// around this week, a few facts each, and the athlete's color scheme. The app writes it as a
/// small JSON file into the App Group container it shares with its widget extension
/// (`WeekSnapshotFile`); the widget only reads it. Nothing leaves the device: no network, no
/// account, no shared `UserDefaults`.
///
/// The snapshot holds two weeks from this week's Monday, so the widget still shows the right
/// week after a Monday midnight the app didn't see; the days it marks and the next session it
/// names are worked out at each timeline entry (`week(at:)`, `nextSession(at:)`), so "today" and
/// "missed" move on at midnight without the app.
nonisolated public struct WeekSnapshot: Codable, Equatable, Sendable {
    /// Raised when the file's meaning changes; a widget reads another version as no snapshot.
    public static let currentVersion = 1
    /// The App Group the app and its widget extension share (`group.` + the app's bundle id).
    public static let appGroupIdentifier = "group.com.thomasbirkmaier.capybara-ios"
    /// The file's name in the App Group container.
    public static let fileName = "week-snapshot.json"
    /// The widget's kind, for `WidgetCenter.reloadTimelines(ofKind:)`.
    public static let widgetKind = "CapybaraThisWeek"
    /// What a tap on the widget opens: the Today tab (`RootTabView`'s `onOpenURL`).
    public static let todayURL = URL(string: "capybara://today")

    /// Whether `url` is the widget's link to Today.
    public static func isTodayLink(_ url: URL) -> Bool {
        url.scheme == "capybara" && url.host() == "today"
    }

    /// Issue #1093: the Lock Screen widget's kind ("Next session"), reloaded with "This week".
    public static let lockScreenWidgetKind = "CapybaraNextSession"
    /// Issue #1093: what a tap on the Lock Screen widget opens: the same as the action "Start
    /// today's session" (`RootTabView`'s `onOpenURL`).
    public static let todaysSessionURL = URL(string: "capybara://todays-session")

    /// Whether `url` is the Lock Screen widget's link to today's session.
    public static func isTodaysSessionLink(_ url: URL) -> Bool {
        url.scheme == "capybara" && url.host() == "todays-session"
    }

    /// A session's state when the snapshot was written.
    nonisolated public enum Status: String, Codable, Sendable {
        case planned
        case done
        case skipped
    }

    /// One session of the block.
    nonisolated public struct Session: Codable, Equatable, Sendable {
        /// The start of the session's day (local midnight).
        public var day: Date
        public var isRide: Bool
        public var status: Status
        /// "Strength", or the ride's name.
        public var title: String
        /// The planned start time in minutes after midnight (issue #942), while it still applies.
        public var startMinute: Int?

        public init(day: Date, isRide: Bool, status: Status, title: String, startMinute: Int? = nil) {
            self.day = day
            self.isRide = isRide
            self.status = status
            self.title = title
            self.startMinute = startMinute
        }
    }

    /// How one day of the week strip reads.
    nonisolated public enum Mark: Equatable, Sendable {
        /// No session that day.
        case rest
        /// Today or later, still to do.
        case planned(isRide: Bool)
        /// An earlier day still open.
        case missed(isRide: Bool)
        /// Every session of the day that wasn't skipped is done.
        case done(isRide: Bool)
        /// Every session of the day was skipped.
        case skipped(isRide: Bool)
    }

    /// One of the seven days, Monday first.
    nonisolated public struct Day: Equatable, Sendable {
        /// The day's start (local midnight).
        public var date: Date
        /// 0 = Monday … 6 = Sunday.
        public var weekday: Int
        public var isToday: Bool
        public var mark: Mark

        public init(date: Date, weekday: Int, isToday: Bool, mark: Mark) {
            self.date = date
            self.weekday = weekday
            self.isToday = isToday
            self.mark = mark
        }
    }

    public var version: Int
    /// The athlete's scheme (`AppearanceTheme.rawValue`); nil or unknown reads as Lavender.
    public var themeRawValue: String?
    /// Monday of the week the snapshot was written in.
    public var weekStart: Date
    /// The block's sessions from `weekStart` on, in date order, and the next planned one after
    /// them if none of them is still to do.
    public var sessions: [Session]

    public init(
        themeRawValue: String?, weekStart: Date, sessions: [Session], version: Int = WeekSnapshot.currentVersion
    ) {
        self.version = version
        self.themeRawValue = themeRawValue
        self.weekStart = weekStart
        self.sessions = sessions
    }

    /// The scheme the widget draws in.
    public var theme: AppearanceTheme {
        ThemePreference.theme(fromRaw: themeRawValue)
    }

    // MARK: - What the widget shows

    /// The seven days (Monday first) of the week `now` falls in, each with its mark.
    public func week(at now: Date, calendar: Calendar = .current) -> [Day] {
        let monday = Self.mondayFirst(calendar)
        let todayStart = monday.startOfDay(for: now)
        let start = Self.weekStart(of: now, calendar: calendar)
        return (0..<7).map { offset in
            let date = monday.date(byAdding: .day, value: offset, to: start) ?? start
            let dayStart = monday.startOfDay(for: date)
            let ofDay = sessions.filter { monday.startOfDay(for: $0.day) == dayStart }
            return Day(
                date: dayStart, weekday: offset, isToday: dayStart == todayStart,
                mark: Self.mark(of: ofDay, isPast: dayStart < todayStart)
            )
        }
    }

    /// The first session still to do from today on (today's included), by day and start time.
    public func nextSession(at now: Date, calendar: Calendar = .current) -> Session? {
        let todayStart = calendar.startOfDay(for: now)
        let open = sessions.enumerated().filter {
            $0.element.status == .planned && calendar.startOfDay(for: $0.element.day) >= todayStart
        }
        let first = open.min { lhs, rhs in
            let left = calendar.startOfDay(for: lhs.element.day)
            let right = calendar.startOfDay(for: rhs.element.day)
            if left != right { return left < right }
            let leftMinute = lhs.element.startMinute ?? Int.max
            let rightMinute = rhs.element.startMinute ?? Int.max
            if leftMinute != rightMinute { return leftMinute < rightMinute }
            return lhs.offset < rhs.offset
        }
        return first?.element
    }

    /// How a session's day reads next to "now" in the widgets (issue #1093).
    nonisolated public enum RelativeDay: Equatable, Sendable {
        case today
        case tomorrow
        /// Any other day, named by its weekday (the start of that day).
        case other(Date)
    }

    /// `day` as today, tomorrow or another day, as of `now`.
    public static func relativeDay(of day: Date, at now: Date, calendar: Calendar = .current) -> RelativeDay {
        let dayStart = calendar.startOfDay(for: day)
        let todayStart = calendar.startOfDay(for: now)
        if dayStart == todayStart { return .today }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: todayStart), dayStart == tomorrow {
            return .tomorrow
        }
        return .other(dayStart)
    }

    /// Monday 00:00 of the week `date` falls in.
    public static func weekStart(of date: Date, calendar: Calendar = .current) -> Date {
        let monday = mondayFirst(calendar)
        let dayStart = monday.startOfDay(for: date)
        return monday.dateInterval(of: .weekOfYear, for: dayStart)?.start ?? dayStart
    }

    /// The next local midnight after `date`, where the widget's next timeline entry goes.
    public static func nextMidnight(after date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(24 * 60 * 60)
    }

    /// A day's mark from its sessions: done once every session not skipped is done, skipped when
    /// all were skipped, else planned (or missed on an earlier day). The kind is that of the
    /// first session in the deciding state.
    static func mark(of sessions: [Session], isPast: Bool) -> Mark {
        guard let first = sessions.first else { return .rest }
        let counted = sessions.filter { $0.status != .skipped }
        guard !counted.isEmpty else { return .skipped(isRide: first.isRide) }
        if let open = counted.first(where: { $0.status == .planned }) {
            return isPast ? .missed(isRide: open.isRide) : .planned(isRide: open.isRide)
        }
        return .done(isRide: counted[0].isRide)
    }

    private static func mondayFirst(_ calendar: Calendar) -> Calendar {
        var monday = calendar
        monday.firstWeekday = 2
        return monday
    }

    // MARK: - JSON

    /// The file's bytes: stable key order, so an unchanged week writes the same bytes and the
    /// app can skip reloading the widget.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(self)
    }

    /// The snapshot in `data`, or nil when it can't be read or is of another version.
    public static func decode(_ data: Data) -> WeekSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let snapshot = try? decoder.decode(WeekSnapshot.self, from: data),
              snapshot.version == currentVersion
        else { return nil }
        return snapshot
    }
}

/// Reads and writes the snapshot file (issue #962). The app writes into the App Group container
/// (`sharedDirectory()`), the widget reads from it; tests pass a folder of their own.
nonisolated public enum WeekSnapshotFile {
    /// The App Group container, or nil when the build lacks the App Group entitlement.
    public static func sharedDirectory() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WeekSnapshot.appGroupIdentifier)
    }

    /// The snapshot file in `directory`.
    public static func url(in directory: URL) -> URL {
        directory.appendingPathComponent(WeekSnapshot.fileName, isDirectory: false)
    }

    /// The snapshot in `directory`, or nil without a readable one.
    public static func read(from directory: URL) -> WeekSnapshot? {
        guard let data = try? Data(contentsOf: url(in: directory)) else { return nil }
        return WeekSnapshot.decode(data)
    }

    /// Writes `snapshot` into `directory` in one step. Returns false, without writing, when the
    /// file already holds the same bytes.
    @discardableResult
    public static func write(_ snapshot: WeekSnapshot, to directory: URL) throws -> Bool {
        let data = try snapshot.encoded()
        let file = url(in: directory)
        if let existing = try? Data(contentsOf: file), existing == data { return false }
        try data.write(to: file, options: .atomic)
        return true
    }
}
