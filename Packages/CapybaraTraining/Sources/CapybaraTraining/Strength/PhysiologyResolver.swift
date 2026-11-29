import Foundation

/// Resolves which `StrengthSnapshot` snapshot governs a given activity date.
///
/// Plain, `nonisolated` pure resolver — it reads `@Model` objects through nonisolated accessors.
/// Kept out of the model/view so it can be unit-tested directly. A pass that asks for many dates
/// over the same snapshots (a whole history) uses `SnapshotTimeline`, which gives the same answers
/// from one sorted copy.
nonisolated public enum PhysiologyResolver {

    /// The snapshot in effect at `date`: the one with the greatest `effectiveDate` on or before
    /// `date`. A snapshot counts from the start of the day it was entered on (`calendar`), so a
    /// 1RM entered at noon already governs that day's training, whose date sits at 00:00.
    ///
    /// When `date` predates every snapshot, falls back to the earliest one so an old activity
    /// still resolves to *some* zones rather than none. Returns nil only when `snapshots` is
    /// empty.
    ///
    /// Single O(S) pass — no sort, no intermediate array — so this stays cheap to call once per
    /// lookup batch (a day, a set of rows) rather than once per row. Among snapshots tied on
    /// `effectiveDate`, the candidate at-or-before `date` resolves to the LAST one in input
    /// order, and the earliest-fallback candidate resolves to the FIRST — matching the previous
    /// stable-sort-then-`last`/`first` behavior exactly.
    public static func snapshot(
        for date: Date,
        in snapshots: [StrengthSnapshot],
        calendar: Calendar = .current
    ) -> StrengthSnapshot? {
        guard !snapshots.isEmpty else { return nil }
        var atOrBefore: StrengthSnapshot?
        var earliest: StrengthSnapshot?
        for candidate in snapshots {
            if calendar.startOfDay(for: candidate.effectiveDate) <= date {
                if let current = atOrBefore {
                    if candidate.effectiveDate >= current.effectiveDate {
                        atOrBefore = candidate
                    }
                } else {
                    atOrBefore = candidate
                }
            }
            if let current = earliest {
                if candidate.effectiveDate < current.effectiveDate {
                    earliest = candidate
                }
            } else {
                earliest = candidate
            }
        }
        return atOrBefore ?? earliest
    }

    /// The snapshot in effect at `date` without the fallback to the earliest one: nil when every
    /// snapshot starts after the day of `date`. For training that predates the first recorded
    /// 1RM (old blocks imported from records), where a later 1RM would be a value from the
    /// future, not the one that applied then.
    public static func snapshot(
        onOrBefore date: Date,
        in snapshots: [StrengthSnapshot],
        calendar: Calendar = .current
    ) -> StrengthSnapshot? {
        let applicable = snapshots.filter { calendar.startOfDay(for: $0.effectiveDate) <= date }
        return snapshot(for: date, in: applicable, calendar: calendar)
    }
}
