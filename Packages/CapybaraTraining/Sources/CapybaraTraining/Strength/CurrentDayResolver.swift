import Foundation

/// Resolves the "current" training day for highlighting in the block overview and for the
/// "open today's day" action. Pure (`nonisolated enum`) over lightweight candidates so it is
/// directly unit-testable; a `@MainActor` wrapper maps `TrainingDay`s in.
nonisolated public enum CurrentDayResolver {

    public struct Candidate: Equatable, Sendable {
        public var id: UUID
        public var date: Date
        public var isPlanned: Bool

        public init(id: UUID, date: Date, isPlanned: Bool) {
            self.id = id
            self.date = date
            self.isPlanned = isPlanned
        }
    }

    /// The current day's id:
    ///   1. the earliest still-`planned` day — overdue, today, or upcoming; a missed day is
    ///      never silently skipped over, else
    ///   2. the latest day overall (everything is completed/skipped: nothing left to train, so
    ///      highlight the most recent one).
    /// nil only when there are no candidates. `today` is unused by this definition but kept in
    /// the signature for source stability — call sites and tests pass it explicitly.
    public static func currentDayID(in candidates: [Candidate], today: Date = Date()) -> UUID? {
        firstUnfinishedDayID(in: candidates) ?? candidates.max { $0.date < $1.date }?.id
    }

    /// The id of the earliest still-`planned` candidate — the next session to train, whether
    /// that's overdue, today, or in the future. Ordered by calendar day (tie-break by the raw
    /// date, then by stable input order); `nil` when every candidate is `.completed`/`.skipped`.
    public static func firstUnfinishedDayID(
        in candidates: [Candidate], calendar: Calendar = .current
    ) -> UUID? {
        candidates
            .filter(\.isPlanned)
            .min { lhs, rhs in
                let lhsDay = calendar.startOfDay(for: lhs.date)
                let rhsDay = calendar.startOfDay(for: rhs.date)
                return lhsDay != rhsDay ? lhsDay < rhsDay : lhs.date < rhs.date
            }?
            .id
    }
}
