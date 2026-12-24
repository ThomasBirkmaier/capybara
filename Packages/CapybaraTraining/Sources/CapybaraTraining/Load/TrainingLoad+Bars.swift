import Foundation

// Issue #1003: the Load page's history as bars with the fitness line over them, and each block's
// change against the block before it for the "Blocks compared" tiles.
//
// A bar is the mean daily load of its days, so it shares its unit with fitness, which is the
// 42-day mean of the same daily load: one axis carries both.
nonisolated public extension TrainingLoad {

    /// How long a bar is.
    enum Grain: Sendable {
        case day, week, month
    }

    /// The Load page's ranges.
    enum ChartRange: String, CaseIterable, Identifiable, Sendable {
        case sixWeeks, sixMonths, year, all

        public var id: Self { self }

        /// The days counted back from the last day of the curve, that day included; nil for all.
        public var days: Int? {
            switch self {
            case .sixWeeks: 42
            case .sixMonths: 183
            case .year: 365
            case .all: nil
            }
        }

        /// Days for six weeks, weeks for six months and a year, months for everything.
        public var grain: Grain {
            switch self {
            case .sixWeeks: .day
            case .sixMonths, .year: .week
            case .all: .month
            }
        }
    }

    /// One bar of the chart.
    struct Bar: Equatable, Sendable, Identifiable {
        /// The first day it holds: the day, week (Monday) or month start, or the range's first day
        /// where the range cuts it.
        public var start: Date
        /// Where its day, week or month ends (exclusive), also while it still runs.
        public var end: Date
        /// The last day it holds (today for the running one); fitness and fatigue are this day's.
        public var lastDay: Date
        /// How many days it holds.
        public var days: Int
        /// Mean strength and ride load a day over `days`.
        public var strength: Double
        public var ride: Double
        public var fitness: Double
        public var fatigue: Double

        public var id: Date { start }
        public var total: Double { strength + ride }
        public var form: Double { fitness - fatigue }
    }

    /// The bars of `range` over `days` (the curve, oldest first): the last `range.days` days,
    /// grouped by day, Monday week or calendar month of `calendar`. A bar the range cuts, or the
    /// one running until the last day, divides only by the days it holds.
    static func bars(days: [Day], range: ChartRange, calendar: Calendar) -> [Bar] {
        guard let last = days.last?.date else { return [] }
        var shown = days
        if let count = range.days,
           let first = calendar.date(byAdding: .day, value: -(count - 1), to: last) {
            let firstDay = calendar.startOfDay(for: first)
            shown = days.filter { $0.date >= firstDay }
        }
        var bars: [Bar] = []
        for day in shown {
            let end = bucketEnd(of: day.date, grain: range.grain, calendar: calendar)
            if let index = bars.indices.last, bars[index].end == end {
                // Sums for now; divided by the days below.
                bars[index].lastDay = day.date
                bars[index].days += 1
                bars[index].strength += day.strength
                bars[index].ride += day.ride
                bars[index].fitness = day.fitness
                bars[index].fatigue = day.fatigue
            } else {
                bars.append(Bar(
                    start: day.date, end: end, lastDay: day.date, days: 1, strength: day.strength,
                    ride: day.ride, fitness: day.fitness, fatigue: day.fatigue
                ))
            }
        }
        return bars.map { bar in
            var mean = bar
            mean.strength = bar.strength / Double(bar.days)
            mean.ride = bar.ride / Double(bar.days)
            return mean
        }
    }

    /// The end (exclusive) of the day, week or month `date` lies in.
    private static func bucketEnd(of date: Date, grain: Grain, calendar: Calendar) -> Date {
        let component: Calendar.Component = switch grain {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        return calendar.dateInterval(of: component, for: date)?.end ?? date.addingTimeInterval(86_400)
    }

    // MARK: - Blocks compared

    /// A block's change against the block before it (+0.1 = 10 % more); nil where either side
    /// has no value or the earlier one is 0.
    struct BlockChange: Equatable, Sendable {
        /// Strength and ride load a week together.
        public var load: Double?
        public var rideTime: Double?
        public var twentyMinutes: Double?
        public var fiveMinutes: Double?
    }

    /// Every block's change against the block that started before it, by block id. The first
    /// block has none, and neither has a block shorter than a week (one that just started): its
    /// few days, counted as a whole week, would read as a large drop.
    /// A week is counted in calendar days (review CR22), so a one-week block over a clock change
    /// still has one.
    static func blockChanges(_ figures: [BlockFigures], calendar: Calendar = .current) -> [UUID: BlockChange] {
        let sorted = figures.sorted { $0.window.start < $1.window.start }
        var changes: [UUID: BlockChange] = [:]
        for (previous, current) in zip(sorted, sorted.dropFirst())
        where (calendar.dateComponents([.day], from: current.window.start, to: current.window.end).day ?? 0) >= 7 {
            changes[current.id] = BlockChange(
                load: relativeChange(current.totalLoadPerWeek, previous.totalLoadPerWeek),
                rideTime: relativeChange(current.rideHoursPerWeek, previous.rideHoursPerWeek),
                twentyMinutes: relativeChange(
                    current.bestTwentyMinutes.map(Double.init), previous.bestTwentyMinutes.map(Double.init)
                ),
                fiveMinutes: relativeChange(
                    current.bestFiveMinutes.map(Double.init), previous.bestFiveMinutes.map(Double.init)
                )
            )
        }
        return changes
    }

    private static func relativeChange(_ now: Double?, _ before: Double?) -> Double? {
        guard let now, let before, before > 0 else { return nil }
        return now / before - 1
    }
}
