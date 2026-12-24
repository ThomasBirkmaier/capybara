import Foundation

extension BlockPlanner {

    /// Where the strength days of `cycle` were planned on the block's `weekdays` (review 18), by
    /// template day id. A session moved to another day, or trained on another one, keeps its
    /// planned order (`sortOrder`) but not its date, so a new week built from the dates would
    /// start too early, double the spacing or put every session on the moved weekday. Each day
    /// that still sits on a training weekday says where the week's first session lay: as many
    /// training weekdays before it as there are sessions before it. The place most days agree on
    /// wins, the earliest on a tie (a session is moved later more often than earlier). Empty
    /// without weekdays or without a day on one; a day then keeps its own date.
    static func plannedStrengthDates(
        of cycle: TrainingCycle, weekdays: [Int], calendar: Calendar
    ) -> [UUID: Date] {
        let weekdays = TrainingWeekdaySchedule.normalized(weekdays)
        let strength = templateDays(of: cycle).filter { !$0.isCycling }
        guard !weekdays.isEmpty, !strength.isEmpty else { return [:] }
        var votes: [Date: Int] = [:]
        for (rank, day) in strength.enumerated() {
            let date = calendar.startOfDay(for: day.date)
            guard weekdays.contains(calendar.component(.weekday, from: date)) else { continue }
            votes[trainingWeekday(rank, before: date, weekdays: weekdays, calendar: calendar), default: 0] += 1
        }
        guard let first = votes.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return [:] }
        let dates = TrainingWeekdaySchedule.dates(
            count: strength.count, startingAt: first, weekdays: weekdays, calendar: calendar
        )
        return Dictionary(zip(strength.map(\.id), dates), uniquingKeysWith: { first, _ in first })
    }

    /// Days from the earliest to the latest of `dates` (0 without any; `fallback` stands in).
    static func spanDays(of dates: [Date], from fallback: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: dates.min() ?? fallback, to: dates.max() ?? fallback).day ?? 0
    }

    /// The training weekday `count` training weekdays before `date` (itself for 0).
    private static func trainingWeekday(
        _ count: Int, before date: Date, weekdays: [Int], calendar: Calendar
    ) -> Date {
        var cursor = date
        var left = count
        while left > 0 {
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
            if weekdays.contains(calendar.component(.weekday, from: cursor)) { left -= 1 }
        }
        return cursor
    }
}
