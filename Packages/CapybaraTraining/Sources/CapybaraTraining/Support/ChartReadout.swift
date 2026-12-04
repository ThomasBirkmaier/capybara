import Foundation

/// What a chart shows under the athlete's finger (issue #865): which data point the finger is
/// nearest, and the value each of the chart's lines has there. The app draws a thin rule at that
/// point and a small box with its values; this type only decides what they show, so every chart
/// reads the same way.
nonisolated public enum ChartReadout {

    /// The index of the position nearest `x`, the earlier one when two are equally near; nil when
    /// there are no positions. Positions need not be sorted, non-finite ones never match.
    public static func nearestIndex(to x: Double, in positions: [Double]) -> Int? {
        guard x.isFinite else { return nil }
        var bestIndex: Int?
        var bestDistance = Double.infinity
        var bestPosition = Double.infinity
        for (index, position) in positions.enumerated() where position.isFinite {
            let distance = abs(position - x)
            if distance < bestDistance || (distance == bestDistance && position < bestPosition) {
                bestIndex = index
                bestDistance = distance
                bestPosition = position
            }
        }
        return bestIndex
    }

    /// The index of the date nearest `date`, compared by calendar day: the finger's day counts
    /// from its start, so any time of a day with a point picks that point. The earlier one wins a
    /// tie; nil when there are no dates.
    public static func nearestIndex(
        to date: Date, in dates: [Date], calendar: Calendar = .current
    ) -> Int? {
        let day = calendar.startOfDay(for: date).timeIntervalSinceReferenceDate
        return nearestIndex(
            to: day, in: dates.map { calendar.startOfDay(for: $0).timeIntervalSinceReferenceDate }
        )
    }

    /// The sample of an evenly sampled trace (one sample every `step` from 0, such as a ride's
    /// 10-second means) that covers `x`, the first or last sample before or after the trace; nil
    /// for an empty trace or an invalid step.
    public static func sampleIndex(at x: Double, step: Double, count: Int) -> Int? {
        guard count > 0, step > 0, x.isFinite else { return nil }
        let index = Int((x / step).rounded(.down))
        return min(max(index, 0), count - 1)
    }

    /// The trend sample nearest `date` within the segment that spans it; nil in a break between
    /// segments, before the first and after the last, where the chart draws no trend.
    public static func trendSample(
        at date: Date, in segments: [[SmoothedTrend.Sample]], calendar: Calendar = .current
    ) -> SmoothedTrend.Sample? {
        let day = calendar.startOfDay(for: date)
        for segment in segments {
            guard let first = segment.first, let last = segment.last,
                  calendar.startOfDay(for: first.date) <= day, day <= calendar.startOfDay(for: last.date)
            else { continue }
            return nearestIndex(to: date, in: segment.map(\.date), calendar: calendar).map { segment[$0] }
        }
        return nil
    }

    /// The value a step line (entered or tracked values, each held until the next) has on `date`'s
    /// day: the last step on or before it (of two at the same time, the later listed); nil before
    /// the first step.
    public static func stepValue<Value>(
        at date: Date, in steps: [(date: Date, value: Value)], calendar: Calendar = .current
    ) -> Value? {
        let day = calendar.startOfDay(for: date)
        var best: (date: Date, value: Value)?
        for step in steps where calendar.startOfDay(for: step.date) <= day {
            if let current = best, step.date < current.date { continue }
            best = step
        }
        return best?.value
    }
}
