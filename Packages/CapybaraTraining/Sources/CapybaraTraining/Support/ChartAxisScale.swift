import Foundation

/// The axes of the history charts (issue #1101): how far the value axis reaches and which days
/// a short time axis names. The app's charts only draw what this decides, so a small change
/// looks as small as it is on every one of them.
nonisolated public enum ChartAxisScale {

    /// The value axis spans at least this share of the values it shows: a change of 2 % fills a
    /// fifth of the height, not all of it.
    public static let minimumSpanShare = 0.1
    /// …and at least this many units, so values near zero (a few reps, an RPE) keep an axis.
    public static let minimumSpan = 2.0
    /// A time axis shorter than this names whole days of its own; a longer one keeps the
    /// chart's automatic marks, which already fall on days, weeks or months.
    public static let dayTicksBelowDays = 21
    /// At most this many named days on a short time axis.
    public static let maximumDayTicks = 4

    /// A value axis around `values`: their span with a tenth added on each side, widened about
    /// the middle to at least `minimumSpanShare` of the largest value's size and at least
    /// `minimumSpan`. It never goes below zero for values that don't, and it never collapses
    /// for equal values (Swift Charts then draws no labels or an inverted axis). A span that is
    /// only rounding noise counts as none: the trend of a constant value strays from it by a few
    /// 1e-13. No finite values give `0...1`.
    public static func valueDomain(_ values: [Double]) -> ClosedRange<Double> {
        let finite = values.filter(\.isFinite)
        guard let low = finite.min(), let high = finite.max() else { return 0...1 }
        let size = max(abs(low), abs(high))
        let span = high - low
        let isFlat = span <= max(size, 1) * 1e-6
        let width = max(isFlat ? 0 : span * 1.2, size * minimumSpanShare, minimumSpan)
        let middle = isFlat ? high : (low + high) / 2
        let lower = middle - width / 2
        return (low >= 0 ? max(0, lower) : lower)...(middle + width / 2)
    }

    /// The days to name on a time axis from `start` to `end`: the middle of each whole day that
    /// lies inside it, where a chart draws that day's mark (`unit: .day`), every so many days so
    /// at most `maximumDayTicks` remain; nil for an axis of `dayTicksBelowDays` days or more,
    /// where the chart's own marks are fine. Without a day's middle inside the axis, the axis's
    /// own middle, named by its day. A short axis left to the chart would name hours ("19 Dec at
    /// 09"), whose labels overlap.
    public static func dayTicks(from start: Date, to end: Date, calendar: Calendar = .current) -> [Date]? {
        guard end > start else { return [start] }
        guard end.timeIntervalSince(start) < Double(dayTicksBelowDays) * 86_400 else { return nil }
        var dayStart = calendar.startOfDay(for: start)
        var middles: [Date] = []
        while dayStart <= end, let next = calendar.date(byAdding: .day, value: 1, to: dayStart) {
            let middle = dayStart.addingTimeInterval(next.timeIntervalSince(dayStart) / 2)
            if middle >= start, middle <= end { middles.append(middle) }
            dayStart = next
        }
        guard !middles.isEmpty else { return [start.addingTimeInterval(end.timeIntervalSince(start) / 2)] }
        let step = Int((Double(middles.count) / Double(maximumDayTicks)).rounded(.up))
        return stride(from: 0, to: middles.count, by: max(1, step)).map { middles[$0] }
    }
}
