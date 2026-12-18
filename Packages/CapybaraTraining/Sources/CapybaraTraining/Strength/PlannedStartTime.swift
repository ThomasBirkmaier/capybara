import Foundation

/// Issue #942: a session's planned start time, as minutes after local midnight. A plan from
/// Claude names it as `"HH:mm"` (`startTime`); the day stores it in `plannedStartMinute`, apart
/// from its `date`, which stays the start of the day.
nonisolated public enum PlannedStartTime {
    /// The minutes of a day: 00:00 is 0, 23:59 is 1439.
    public static let validMinutes = 0...1_439

    /// The minutes `text` names: exactly `HH:mm` on a 24-hour clock (`"07:15"`, `"18:30"`), else
    /// nil (`"24:00"`, `"7:30"`, `"18:5"`, `" 18:30"`, anything else).
    public static func minute(from text: String) -> Int? {
        let characters = Array(text)
        guard characters.count == 5, characters[2] == ":" else { return nil }
        let digits = [characters[0], characters[1], characters[3], characters[4]]
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let hour = Int(String(digits[0...1])), let minute = Int(String(digits[2...3])),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    /// `minute` as `HH:mm`, the way plans and the export write it.
    public static func text(_ minute: Int) -> String {
        let clamped = min(max(minute, validMinutes.lowerBound), validMinutes.upperBound)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    /// The moment `minute` names on the calendar day of `day`, by the wall clock, so a day the
    /// clocks change still starts at the written time. In the hour a spring change skips, the
    /// calendar picks the next valid moment.
    public static func moment(minute: Int, on day: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        let clamped = min(max(minute, validMinutes.lowerBound), validMinutes.upperBound)
        return calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: start)
            ?? start.addingTimeInterval(TimeInterval(clamped * 60))
    }

    /// `minute` in the phone's time format (`"07:15"`, `"7:15 AM"`), as Today and the plan show it.
    public static func label(
        _ minute: Int, locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        // Any day without a clock change; only the time of day is shown.
        let reference = moment(minute: minute, on: Date(timeIntervalSinceReferenceDate: 0), calendar: calendar)
        let style = Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone
        )
        return reference.formatted(style)
    }

    /// What a week plan or revision does to a day's start time.
    nonisolated public enum Change: Equatable, Sendable {
        /// No `startTime`: the day keeps the one it has.
        case keep
        /// `startTime` `"HH:mm"`.
        case set(Int)
        /// `startTime` `""`: the day has no start time any more.
        case clear

        /// The `startTime` field read as a change; nil when it is no valid time.
        public init?(field: String?) {
            guard let field else { self = .keep; return }
            if field.isEmpty { self = .clear; return }
            guard let minute = PlannedStartTime.minute(from: field) else { return nil }
            self = .set(minute)
        }

        /// The start time after the change, from the one before.
        public func applied(to current: Int?) -> Int? {
            switch self {
            case .keep: current
            case .set(let minute): minute
            case .clear: nil
            }
        }

        /// Whether it changes `current`.
        public func changes(_ current: Int?) -> Bool { applied(to: current) != current }
    }
}

extension TrainingDay {
    /// Issue #942: the planned start time while it still means something — the day is planned,
    /// not started and has nothing logged. Display, export and calendar read only this, so a
    /// trained, skipped or started session never shows a planned time.
    public var scheduledStartMinute: Int? {
        guard let minute = plannedStartMinute, PlannedStartTime.validMinutes.contains(minute),
              status == .planned, startedAt == nil, rideResult == nil,
              !exercises.contains(where: { $0.loggedSets.contains(where: \.holdsRecordedValue) })
        else { return nil }
        return minute
    }

    /// `scheduledStartMinute` in the phone's time format, or nil without one.
    public var startTimeLabel: String? {
        scheduledStartMinute.map { PlannedStartTime.label($0) }
    }
}
