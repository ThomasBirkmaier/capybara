import Foundation

/// The calendar entry of a training session (issue #519), as plain values: what "Add week to
/// calendar" writes for a planned session, and how an existing entry follows its day — moved in
/// the app, it moves by whole days and keeps its time; finished, it covers exactly the real
/// training time (issue #913: from Start to the last logged set) and lists what
/// was done; skipped, it is marked, never deleted. Pure — no
/// `EventKit`, no SwiftData — so the app's EventKit side only copies `Event` in and out.
///
/// Like `CalendarEventContent` (issue #321), the texts are plain English literals.
nonisolated public enum CalendarSessionSync {

    /// The day as the calendar needs it. Built from a `TrainingDay` with `session(for:unit:)`.
    nonisolated public struct Session: Equatable, Sendable {
        public var date: Date
        public var status: TrainingDayStatus
        public var isCycling: Bool
        /// The ride's name; empty for strength.
        public var rideName: String
        public var blockName: String
        public var note: String
        public var startedAt: Date?
        public var latestCompletedAt: Date?
        public var durationSeconds: Double?
        /// The planned length: the ride's segments, nil for strength (`defaultStrengthSeconds`).
        public var plannedSeconds: Int?
        /// A finished ride's recorded start and end.
        public var rideStartedAt: Date?
        public var rideFinishedAt: Date?
        /// What a finished session did, for the notes (`CalendarEventContent` or the ride summary).
        public var doneNotes: String
        /// Issue #942: the session's own planned start time in minutes after midnight
        /// (`TrainingDay.scheduledStartMinute`); it wins over the chosen time. nil = none.
        public var startMinute: Int?

        public init(
            date: Date, status: TrainingDayStatus, isCycling: Bool, rideName: String = "",
            blockName: String = "", note: String = "", startedAt: Date? = nil, latestCompletedAt: Date? = nil,
            durationSeconds: Double? = nil, plannedSeconds: Int? = nil, rideStartedAt: Date? = nil,
            rideFinishedAt: Date? = nil, doneNotes: String = "", startMinute: Int? = nil
        ) {
            self.date = date
            self.status = status
            self.isCycling = isCycling
            self.rideName = rideName
            self.blockName = blockName
            self.note = note
            self.startedAt = startedAt
            self.latestCompletedAt = latestCompletedAt
            self.durationSeconds = durationSeconds
            self.plannedSeconds = plannedSeconds
            self.rideStartedAt = rideStartedAt
            self.rideFinishedAt = rideFinishedAt
            self.doneNotes = doneNotes
            self.startMinute = startMinute
        }
    }

    /// The parts of a calendar event the app owns.
    nonisolated public struct Event: Equatable, Sendable {
        public var title: String
        public var notes: String
        public var start: Date
        public var end: Date
        public var isAllDay: Bool

        public init(title: String, notes: String, start: Date, end: Date, isAllDay: Bool) {
            self.title = title
            self.notes = notes
            self.start = start
            self.end = end
            self.isAllDay = isAllDay
        }
    }

    /// When a planned session goes into the calendar: minutes after midnight, or nil for all day.
    nonisolated public struct Times: Equatable, Sendable {
        public var strengthStartMinute: Int?
        public var rideStartMinute: Int?

        public init(strengthStartMinute: Int?, rideStartMinute: Int?) {
            self.strengthStartMinute = strengthStartMinute
            self.rideStartMinute = rideStartMinute
        }
    }

    /// The assumed length of a planned strength session.
    public static let defaultStrengthSeconds = 3_600

    // MARK: - New entry

    /// The entry "Add week to calendar" (or "Add to Calendar") creates: a finished session covers
    /// exactly its real time; anything else lands on its day at its own start time (issue #942),
    /// else at the chosen time, for its planned length, or all day.
    public static func newEvent(for session: Session, times: Times, calendar: Calendar = .current) -> Event {
        if session.status == .completed, let window = actualWindow(session) {
            return Event(
                title: title(session), notes: notes(session), start: window.start, end: window.end, isAllDay: false
            )
        }
        let day = calendar.startOfDay(for: session.date)
        let chosen = session.isCycling ? times.rideStartMinute : times.strengthStartMinute
        guard let minute = session.startMinute ?? chosen else {
            let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            return Event(title: title(session), notes: notes(session), start: day, end: end, isAllDay: true)
        }
        let length = TimeInterval(session.plannedSeconds.flatMap { $0 > 0 ? $0 : nil } ?? defaultStrengthSeconds)
        // By the wall clock, so a day the clocks change still starts at the written time.
        let start = PlannedStartTime.moment(minute: minute, on: day, calendar: calendar)
        return Event(
            title: title(session), notes: notes(session), start: start, end: start + length, isAllDay: false
        )
    }

    // MARK: - Keeping in step

    /// The entry as it should be now, or nil when it already is. A finished session takes its
    /// real time (when one resolves); otherwise the entry moves by whole days onto the session's
    /// day and keeps its time of day and length — a time changed in the Calendar app stays.
    public static func updated(
        _ event: Event, for session: Session, calendar: Calendar = .current
    ) -> Event? {
        var next = event
        next.title = title(session)
        next.notes = notes(session)
        if session.status == .completed, let window = actualWindow(session) {
            next.start = window.start
            next.end = window.end
            next.isAllDay = false
        } else {
            let days = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: event.start), to: calendar.startOfDay(for: session.date)
            ).day ?? 0
            if days != 0 {
                next.start = calendar.date(byAdding: .day, value: days, to: event.start) ?? event.start
                next.end = calendar.date(byAdding: .day, value: days, to: event.end) ?? event.end
            }
        }
        return next == event ? nil : next
    }

    // MARK: - Texts

    /// "Strength · Hypertrophy", "Ride · Threshold 3 × 8"; "✓ …" once done, "Skipped: …".
    public static func title(_ session: Session) -> String {
        let kind = session.isCycling ? "Ride" : "Strength"
        let detail = session.isCycling ? session.rideName : session.blockName
        let name = detail.isEmpty ? kind : "\(kind) · \(detail)"
        switch session.status {
        case .planned: return name
        case .completed: return "✓ \(name)"
        case .skipped: return "Skipped: \(name)"
        }
    }

    public static func notes(_ session: Session) -> String {
        var parts: [String] = []
        switch session.status {
        case .planned:
            parts.append("Planned in Capybara.")
        case .skipped:
            parts.append("Skipped in Capybara.")
        case .completed:
            if !session.doneNotes.isEmpty { parts.append(session.doneNotes) }
        }
        if !session.note.isEmpty { parts.append("Note: \(session.note)") }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Helpers

    /// A finished session's real time (issue #913): from Start to the last logged set, or the
    /// recorded ride — never a planned or estimated length.
    private static func actualWindow(_ session: Session) -> CalendarEventWindow.Times? {
        if let start = session.rideStartedAt, let end = session.rideFinishedAt, end >= start {
            return CalendarEventWindow.Times(start: start, end: end)
        }
        return CalendarEventWindow.times(
            startedAt: session.startedAt, latestCompletedAt: session.latestCompletedAt,
            durationSeconds: session.durationSeconds
        )
    }
}

@MainActor
extension CalendarSessionSync {
    /// The calendar's view of `day`.
    public static func session(for day: TrainingDay, unit: UnitSystem) -> Session {
        let result = day.rideResult
        return Session(
            date: day.date, status: day.status, isCycling: day.isCycling, rideName: day.rideName,
            blockName: day.cycle?.block?.name ?? "", note: day.note, startedAt: day.startedAt,
            latestCompletedAt: day.latestCompletedAt, durationSeconds: day.durationSeconds,
            plannedSeconds: day.isCycling ? day.plannedRideSeconds : nil,
            rideStartedAt: result?.startedAt, rideFinishedAt: result?.finishedAt,
            doneNotes: day.status == .completed ? doneNotes(day, unit: unit) : "",
            startMinute: day.scheduledStartMinute
        )
    }

    /// "Add week to calendar"'s split of a week (review 57): the planned sessions from `now`'s day
    /// on that have no entry the calendar still holds, oldest first (strength before a ride on
    /// the same day), and how many sessions are linked to one. An identifier whose event is gone
    /// (deleted in the Calendar app, or a restore on another iPhone) counts as no entry, so the
    /// session can be added again.
    public static func weekToAdd(
        _ days: [TrainingDay], now: Date, calendar: Calendar = .current, eventExists: (String) -> Bool
    ) -> (pending: [TrainingDay], linkedCount: Int) {
        let today = calendar.startOfDay(for: now)
        let linked = days.filter { $0.calendarEventIdentifier.map(eventExists) ?? false }
        let linkedIDs = Set(linked.map(\.id))
        let pending = days
            .filter { $0.status == .planned && !linkedIDs.contains($0.id) && $0.date >= today }
            .sorted { ($0.date, $0.isCycling ? 1 : 0) < ($1.date, $1.isCycling ? 1 : 0) }
        return (pending, linked.count)
    }

    private static func doneNotes(_ day: TrainingDay, unit: UnitSystem) -> String {
        guard day.isCycling else { return CalendarEventContent.notes(for: day, unit: unit) }
        guard let result = day.rideResult else { return "" }
        var lines = ["Duration: \(IOSFormat.stopwatch(result.durationSeconds))"]
        if let power = result.avgPower { lines.append("Avg power: \(Int(clampingRounded: power)) W") }
        if let normalized = result.normalizedPower { lines.append("NP: \(Int(clampingRounded: normalized)) W") }
        if let heartRate = result.avgHeartRate { lines.append("Avg HR: \(Int(clampingRounded: heartRate)) bpm") }
        if let kilojoules = result.kilojoules { lines.append("Work: \(Int(clampingRounded: kilojoules)) kJ") }
        if let rpe = result.rpe { lines.append("RPE: \(IOSFormat.rpe(rpe))") }
        return lines.joined(separator: "\n")
    }
}
