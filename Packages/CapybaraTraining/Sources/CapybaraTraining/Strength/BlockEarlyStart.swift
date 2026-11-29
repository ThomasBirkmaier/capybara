import Foundation

/// "Start now" (issue #784): a scheduled block still waiting for its first day starts today. Its
/// first strength session (#788) moves onto today, keeping its time of day; every other day stays
/// where it was planned, and so does the block's start date. A block counts as started from its earliest day
/// (`TrainingBlock.lifecycleCandidate.firstDay`), so that one move is what starts it.
///
/// The session keeps one date, the day it is trained on, because training load, the weekly
/// series, the 1RM trend, the calendar and the FIT file all read that date. The block's weeks are
/// its cycles, not calendar weeks from the start date, so the session stays in week 1.
///
/// The block it takes over from stays open (#788, Thomas's decision): it moves to Earlier blocks,
/// as when a scheduled block's first day comes, and only the athlete closes it.
nonisolated public enum BlockEarlyStart {

    public enum Availability: Equatable, Sendable {
        /// Scheduled, nothing trained, no session running: "Start now" may start it.
        case allowed
        /// Not a scheduled block waiting for its first day, or something of it is trained.
        case notApplicable
        /// A workout or ride holds the session slot (any block's). Starting now would change the
        /// running block under it, so the athlete finishes or discards it first.
        case sessionRunning
    }

    /// Decides "Start now". `sessionDayIDs` are the day ids the running-session slots point at
    /// (the shared stopwatch and the ride state), `nil` for an empty slot.
    public static func availability(
        _ candidate: BlockLifecycle.Candidate, hasTrainingRecord: Bool, sessionDayIDs: [UUID?],
        today: Date = Date(), calendar: Calendar = .current
    ) -> Availability {
        guard BlockLifecycle.isScheduled(candidate, today: today, calendar: calendar), !hasTrainingRecord else {
            return .notApplicable
        }
        return sessionDayIDs.contains { $0 != nil } ? .sessionRunning : .allowed
    }

    /// One session of the block, as the pick of the first one needs it.
    public struct Session: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var status: TrainingDayStatus
        public var isCycling: Bool

        public init(id: UUID, date: Date, status: TrainingDayStatus, isCycling: Bool) {
            self.id = id
            self.date = date
            self.status = status
            self.isCycling = isCycling
        }
    }

    /// The session "Start now" moves onto today: the earliest planned strength session, since
    /// strength sessions carry the block's order and rides fit around them (issue #788: a ride
    /// planned before the first strength session was pulled forward instead). A block without a
    /// planned strength session moves its earliest ride.
    public static func firstSessionID(of sessions: [Session], calendar: Calendar = .current) -> UUID? {
        let planned = sessions.filter { $0.status == .planned }
        let strength = planned.filter { !$0.isCycling }
        return (strength.isEmpty ? planned : strength).min { $0.date < $1.date }?.id
    }
}

@MainActor
extension TrainingBlock {
    /// `BlockEarlyStart.availability` for this block.
    public func earlyStartAvailability(
        sessionDayIDs: [UUID?], today: Date = Date(), calendar: Calendar = .current
    ) -> BlockEarlyStart.Availability {
        BlockEarlyStart.availability(
            lifecycleCandidate, hasTrainingRecord: hasTrainingRecord, sessionDayIDs: sessionDayIDs,
            today: today, calendar: calendar
        )
    }

    /// The session "Start now" would move onto today.
    public func earlyStartSession(calendar: Calendar = .current) -> TrainingDay? {
        let days = allDays
        let sessions = days.map {
            BlockEarlyStart.Session(id: $0.id, date: $0.date, status: $0.status, isCycling: $0.isCycling)
        }
        let id = BlockEarlyStart.firstSessionID(of: sessions, calendar: calendar)
        return id.flatMap { id in days.first { $0.id == id } }
    }

    /// "Start now" (issue #784): moves the first session onto today. The block running until now
    /// is left open (#788): it moves to Earlier blocks, and only the athlete closes it. Returns the
    /// moved session, or nil when the rule refuses (checked again here). The caller saves.
    @discardableResult
    public func startEarly(
        sessionDayIDs: [UUID?], today: Date = Date(), calendar: Calendar = .current
    ) -> TrainingDay? {
        guard earlyStartAvailability(sessionDayIDs: sessionDayIDs, today: today, calendar: calendar) == .allowed,
              let day = earlyStartSession(calendar: calendar) else { return nil }
        day.date = WeekPlan.moved(day.date, to: today, calendar: calendar)
        return day
    }
}
