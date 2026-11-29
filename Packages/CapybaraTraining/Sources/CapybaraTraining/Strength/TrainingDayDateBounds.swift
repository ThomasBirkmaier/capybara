import Foundation

/// Computes the date window a training day may be moved within, bounded by its nearest
/// chronological neighbour days. A day sits in a chronological schedule and may slide
/// earlier/later but never PAST an adjacent day. Pure (`nonisolated enum`) over lightweight
/// `Date` inputs so it is directly unit-testable; a `@MainActor` wrapper maps `TrainingDay`s in.
nonisolated public enum TrainingDayDateBounds {

    /// The date window a training day may be moved within, bounded by its nearest earlier and
    /// nearest later non-`.skipped` sibling days (compared at calendar-day granularity). Both
    /// fences are EXCLUSIVE of the neighbour's own day: the window stops one day short of each
    /// neighbour, normalised to the start of that day ± 1. `.skipped` neighbours are transparent
    /// — they never fence the window, as if they weren't scheduled at all. The lower edge is
    /// additionally floored at `blockStart` (a block never has a session before it starts) when
    /// there is no earlier neighbour, or at the day's own date when it already lies before (#784).
    /// A nil upper bound = no later neighbour (last day) → unbounded above. `others` need not be
    /// sorted and may contain dates on the same calendar day as `current` (those are ignored).
    public static func bounds(
        for current: Date,
        others: [(date: Date, status: TrainingDayStatus)],
        blockStart: Date,
        calendar: Calendar = .current
    ) -> (lower: Date?, upper: Date?) {
        let currentDay = calendar.startOfDay(for: current)

        var earlier: Date?
        var later: Date?

        for other in others {
            guard other.status != .skipped else { continue }
            let otherDay = calendar.startOfDay(for: other.date)
            if otherDay < currentDay {
                // nearest earlier neighbour = the max "other" day strictly before current
                if let existing = earlier { earlier = max(existing, otherDay) } else { earlier = otherDay }
            } else if otherDay > currentDay {
                // nearest later neighbour = the min "other" day strictly after current
                if let existing = later { later = min(existing, otherDay) } else { later = otherDay }
            }
            // otherDay == currentDay → same calendar day, ignored (neither earlier nor later)
        }

        let lower: Date?
        if let earlier {
            lower = calendar.date(byAdding: .day, value: 1, to: earlier)
        } else {
            // Issue #784: a first session started early lies before the block's start; the
            // window then reaches back to it, so the picker never opens outside its own range.
            lower = min(calendar.startOfDay(for: blockStart), currentDay)
        }
        let upper = later.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) }

        return (lower, upper)
    }
}
