import Foundation

/// A profile's 1RM snapshots in date order, sorted once, so a pass over a whole training history
/// finds the snapshot of a date by bisection instead of reading every snapshot again for every
/// day and every set (issue #702: with five years of training that reading was most of the
/// export's weekly series and focus).
///
/// It answers exactly what `PhysiologyResolver` answers over the same array, ties included; the
/// resolver stays the rule, and `SnapshotTimelineTests` holds the two against each other. Made
/// for one pass and then dropped: it doesn't notice a snapshot added or redated afterwards.
struct SnapshotTimeline {
    private struct Entry {
        let snapshot: StrengthSnapshot
        let effectiveDate: Date
        /// The start of the day the snapshot was entered on, from which it counts.
        let dayStart: Date
    }

    /// Ascending by `effectiveDate`; snapshots with the same date keep the order they came in.
    private let entries: [Entry]

    init(_ snapshots: [StrengthSnapshot], calendar: Calendar = .current) {
        let dated = snapshots.enumerated().map { item in
            (offset: item.offset, snapshot: item.element, date: item.element.effectiveDate)
        }
        entries = dated
            .sorted { ($0.date, $0.offset) < ($1.date, $1.offset) }
            .map { item in
                Entry(
                    snapshot: item.snapshot, effectiveDate: item.date,
                    dayStart: calendar.startOfDay(for: item.date)
                )
            }
    }

    /// `PhysiologyResolver.snapshot(for:in:calendar:)`: the latest snapshot whose day has begun
    /// by `date`, else the earliest one; nil only without any snapshot.
    func snapshot(for date: Date) -> StrengthSnapshot? {
        snapshot(onOrBefore: date) ?? entries.first?.snapshot
    }

    /// `PhysiologyResolver.snapshot(onOrBefore:in:calendar:)`: as above without the fallback to
    /// the earliest snapshot.
    func snapshot(onOrBefore date: Date) -> StrengthSnapshot? {
        let count = leadingCount { $0.dayStart <= date }
        return count > 0 ? entries[count - 1].snapshot : nil
    }

    /// The latest snapshot dated before `date`, to the instant; nil when there is none. What
    /// `PhysiologyResolver.snapshot(for:in:)` finds among the snapshots dated before `date`
    /// (every one of them has begun its day by then, so the fallback never applies).
    func latest(before date: Date) -> StrengthSnapshot? {
        let count = leadingCount { $0.effectiveDate < date }
        return count > 0 ? entries[count - 1].snapshot : nil
    }

    /// How many entries from the start satisfy `holds`, which must be true for the first so many
    /// entries and false for all after them (dates and day starts both ascend with the order).
    private func leadingCount(where holds: (Entry) -> Bool) -> Int {
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if holds(entries[middle]) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
