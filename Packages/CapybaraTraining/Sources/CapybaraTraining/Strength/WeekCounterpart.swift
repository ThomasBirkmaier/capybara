import Foundation

/// "The same session in another week" for a strength day (review 15): what "Also apply to the
/// coming weeks" changes and what "Last week" reads. Rides don't count, a ride started from the
/// Ride tab included, so one free ride in a week never shifts the strength days of it.
nonisolated public enum WeekCounterpart {

    /// The strength day of `cycle` that matches `day` of another week: when both weeks hold as
    /// many strength days, the one in the same planned place (a moved or swapped session keeps
    /// its place); else the one on the same weekday when exactly one is there; else none, since a
    /// guess could change or read another session.
    public static func strengthDay(
        matching day: TrainingDay, in cycle: TrainingCycle, calendar: Calendar = .current
    ) -> TrainingDay? {
        guard !day.isCycling, let ownCycle = day.cycle else { return nil }
        let own = strengthDays(of: ownCycle)
        let other = strengthDays(of: cycle)
        if own.count == other.count, let place = own.firstIndex(where: { $0.id == day.id }) { return other[place] }
        let weekday = calendar.component(.weekday, from: day.date)
        let sameWeekday = other.filter { calendar.component(.weekday, from: $0.date) == weekday }
        return sameWeekday.count == 1 ? sameWeekday[0] : nil
    }

    /// The strength days of a week in their planned order; rides and Ride-tab rides left out.
    static func strengthDays(of cycle: TrainingCycle) -> [TrainingDay] {
        cycle.sortedDays.filter { !$0.isCycling && $0.rideOrigin == nil }
    }
}
