import Foundation
import SwiftData

/// The Plan tab's week bar (issue #517): Monday-to-Sunday weeks with every strength and ride
/// session side by side, and the one rule for moving a session to another day — used by dragging
/// in the bar, by its "Move to …" menu, and by the date in the training header.
///
/// A session moves only while nothing of it is logged (planned, not started), only within its own
/// Monday-to-Sunday week (a week's sessions stay that week's), and never onto a day before today.
/// Two sessions may share a day; a strength session next to a hard ride is flagged, not refused.
nonisolated public enum WeekPlan {

    public struct Candidate: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var status: TrainingDayStatus
        public var isStarted: Bool
        public var isCycling: Bool
        /// A ride with a hard part (`isHard(ride:)`); always false for strength.
        public var isHardRide: Bool

        public init(
            id: UUID, date: Date, status: TrainingDayStatus, isStarted: Bool = false,
            isCycling: Bool, isHardRide: Bool = false
        ) {
            self.id = id
            self.date = date
            self.status = status
            self.isStarted = isStarted
            self.isCycling = isCycling
            self.isHardRide = isHardRide
        }

        /// Nothing of it is logged yet, so its day may still change.
        public var isMovable: Bool { status == .planned && !isStarted }
    }

    public struct Day: Equatable, Sendable {
        /// 0 = Monday … 6 = Sunday.
        public var weekday: Int
        public var date: Date
        public var isToday: Bool
        /// The day's sessions, strength first, then by time of day.
        public var sessions: [Candidate]

        /// Strength and a hard ride on the same day: worth a hint, never refused.
        public var hasStrengthAndHardRide: Bool {
            sessions.contains { !$0.isCycling && $0.status != .skipped }
                && sessions.contains { $0.isCycling && $0.isHardRide && $0.status != .skipped }
        }
    }

    public struct Week: Equatable, Sendable {
        /// Monday, start of day.
        public var start: Date
        public var days: [Day]
    }

    /// `count` consecutive weeks from the week holding `today` (offset 0) on, each Monday to
    /// Sunday with the candidates that fall on its days.
    public static func weeks(
        of candidates: [Candidate], today: Date = Date(), count: Int = 2, calendar: Calendar = .current
    ) -> [Week] {
        let calendar = calendar.mondayFirst
        let firstStart = weekStart(of: today, calendar: calendar)
        let todayStart = calendar.startOfDay(for: today)
        return (0..<max(count, 0)).map { weekOffset in
            let start = calendar.date(byAdding: .day, value: weekOffset * 7, to: firstStart) ?? firstStart
            let days = (0..<7).map { offset in
                let date = calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: start) ?? start)
                let sessions = candidates
                    .filter { calendar.isDate($0.date, inSameDayAs: date) }
                    .sorted { ($0.isCycling ? 1 : 0, $0.date) < ($1.isCycling ? 1 : 0, $1.date) }
                return Day(weekday: offset, date: date, isToday: date == todayStart, sessions: sessions)
            }
            return Week(start: start, days: days)
        }
    }

    /// The days of its own week `candidate` may move to: not its current day, not before today.
    /// Empty when it isn't movable.
    public static func targets(
        for candidate: Candidate, today: Date = Date(), calendar: Calendar = .current
    ) -> [Date] {
        guard candidate.isMovable else { return [] }
        let calendar = calendar.mondayFirst
        let start = weekStart(of: candidate.date, calendar: calendar)
        let todayStart = calendar.startOfDay(for: today)
        let current = calendar.startOfDay(for: candidate.date)
        return (0..<7).compactMap { offset in
            let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: start) ?? start)
            return day != current && day >= todayStart ? day : nil
        }
    }

    public static func canMove(
        _ candidate: Candidate, to target: Date, today: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        let day = calendar.startOfDay(for: target)
        return targets(for: candidate, today: today, calendar: calendar).contains(day)
    }

    /// `date` placed on `target`'s day, keeping its time of day.
    public static func moved(_ date: Date, to target: Date, calendar: Calendar = .current) -> Date {
        let time = calendar.dateComponents([.hour, .minute, .second], from: date)
        return calendar.date(
            bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0,
            of: calendar.startOfDay(for: target)
        ) ?? calendar.startOfDay(for: target)
    }

    /// Whether a ride counts as hard for the same-day hint. `segments` are the ride's planned
    /// parts as seconds with their power as a share of FTP (1.0 = 100 %); `nil` power = no
    /// target. Hard means at least 5 minutes at 90 % of FTP or more (threshold and above), or any
    /// part at 120 % or more (VO2max, anaerobic, sprint).
    public static func isHard(ride segments: [(seconds: Int, fractionOfFTP: Double?)]) -> Bool {
        let thresholdSeconds = segments
            .filter { ($0.fractionOfFTP ?? 0) >= 0.9 }
            .reduce(0) { $0 + $1.seconds }
        return thresholdSeconds >= 300 || segments.contains { ($0.fractionOfFTP ?? 0) >= 1.2 }
    }

    public static func weekStart(of date: Date, calendar: Calendar = .current) -> Date {
        let calendar = calendar.mondayFirst
        return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}

@MainActor
extension WeekPlan {
    /// The candidate for a training day, with its hardness from the plan.
    public static func candidate(for day: TrainingDay) -> Candidate {
        Candidate(
            id: day.id, date: day.date, status: day.status, isStarted: day.startedAt != nil,
            isCycling: day.isCycling, isHardRide: day.isCycling && isHard(day)
        )
    }

    /// Moves `day` onto `target`'s day, keeping its time of day — the one write behind dragging,
    /// the "Move to …" menu and the training header's date. The caller checks `canMove` where
    /// the rule applies (the header has its own neighbour fence) and saves.
    public static func move(_ day: TrainingDay, to target: Date, calendar: Calendar = .current) {
        day.date = moved(day.date, to: target, calendar: calendar)
    }

    /// What a move in the Plan tab's week bar does (review 21), by the rule of the date in the
    /// plan (`TrainingDay.moveInPlan`): a move the bar allows (`canMove`) happens, unless it starts
    /// the session's scheduled block, which is asked first, and refused while a session is held
    /// (`sessionDayIDs`, the workout and ride slots). Dragging, the menu and VoiceOver all go
    /// through it.
    public enum BarMove: Equatable, Sendable {
        case moves, startsBlock, refused
    }

    public static func barMove(
        _ day: TrainingDay, to target: Date, sessionDayIDs: [UUID?], today: Date = Date(),
        calendar: Calendar = .current
    ) -> BarMove {
        guard canMove(candidate(for: day), to: target, today: today, calendar: calendar) else { return .refused }
        guard day.moveStartsBlock(to: target, today: today, calendar: calendar) else { return .moves }
        return sessionDayIDs.contains { $0 != nil } ? .refused : .startsBlock
    }

    private static func isHard(_ day: TrainingDay) -> Bool {
        if let template = day.rideTemplate {
            // Relative targets: sprint, anaerobic and MAP references are hard by nature.
            return isHard(ride: template.segments.map { segment -> (seconds: Int, fractionOfFTP: Double?) in
                guard let power = segment.power else { return (segment.seconds, nil) }
                let mid = (power.lowerPercent + power.upperPercent) / 200
                return (segment.seconds, power.reference == .threshold ? mid : max(mid, 1.2))
            })
        }
        guard let ftp = day.ownerPowerProfile?.watts(for: .threshold), ftp > 0 else { return false }
        let watts = Double(ftp)
        return isHard(ride: day.rideSegments.map { segment -> (seconds: Int, fractionOfFTP: Double?) in
            (segment.seconds, segment.power.map { ($0.lower + $0.upper) / 2 / watts })
        })
    }
}
