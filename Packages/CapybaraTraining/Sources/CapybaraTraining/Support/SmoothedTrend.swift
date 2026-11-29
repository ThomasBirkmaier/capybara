import Foundation

/// A calm trend through scattered day readings (issue #724): the line a history chart draws in the
/// foreground instead of connecting every day, with a band for how far the days typically stray
/// from it.
///
/// Each sample is a Gaussian-weighted local straight-line fit through the readings around it
/// (`bandwidthDays` is one standard deviation of the kernel), read at the sample's date, so the
/// newest sample follows a steady rise instead of lagging behind it like a plain mean would; it
/// stays within the readings it rests on. Its band is `bandDeviations` weighted standard deviations
/// of the readings around that line to either side. Samples sit every `stepDays` from the first reading to the last.
/// Where the readings around a sample weigh less than `minimumWeight` in total (a long break), the
/// trend has nothing to say: the sample is left out and the line splits into separate segments
/// there. A segment needs at least two samples, so a lone reading draws no trend.
nonisolated public enum SmoothedTrend {

    /// About five weeks: a heavy and a light week even out, a block-long change still shows.
    public static let defaultBandwidthDays = 35.0
    public static let defaultStepDays = 4.0
    /// Roughly one and a half readings close by.
    public static let defaultMinimumWeight = 1.5
    /// The band spans the middle 60 % of a normal spread.
    public static let defaultBandDeviations = 0.84

    /// One point of the trend.
    nonisolated public struct Sample: Equatable, Sendable {
        public var date: Date
        public var value: Double
        public var low: Double
        public var high: Double

        public init(date: Date, value: Double, low: Double, high: Double) {
            self.date = date
            self.value = value
            self.low = low
            self.high = high
        }
    }

    /// One reading: a day and its value.
    nonisolated public struct Reading: Equatable, Sendable {
        public var date: Date
        public var value: Double

        public init(date: Date, value: Double) {
            self.date = date
            self.value = value
        }
    }

    /// The trend's segments, oldest first; empty when the readings carry too little to draw one.
    public static func segments(
        _ readings: [Reading],
        bandwidthDays: Double = defaultBandwidthDays,
        stepDays: Double = defaultStepDays,
        minimumWeight: Double = defaultMinimumWeight,
        bandDeviations: Double = defaultBandDeviations
    ) -> [[Sample]] {
        let sorted = readings.filter { $0.value.isFinite }.sorted { $0.date < $1.date }
        guard let first = sorted.first?.date, let last = sorted.last?.date,
              bandwidthDays > 0, stepDays > 0 else { return [] }
        let sigma = bandwidthDays * 86_400
        let step = stepDays * 86_400
        let reach = 4 * sigma
        var dates: [Date] = []
        var date = first
        while date < last {
            dates.append(date)
            date = date.addingTimeInterval(step)
        }
        dates.append(last)

        var result: [[Sample]] = []
        var current: [Sample] = []
        var lower = 0
        for date in dates {
            while lower < sorted.count, sorted[lower].date.timeIntervalSince(date) < -reach { lower += 1 }
            var upper = lower
            while upper < sorted.count, sorted[upper].date.timeIntervalSince(date) <= reach { upper += 1 }
            let nearby = sorted[lower..<upper].map { reading in
                Neighbor(x: reading.date.timeIntervalSince(date) / sigma, y: reading.value)
            }
            let fitted = fit(nearby, at: date, minimumWeight: minimumWeight, bandDeviations: bandDeviations)
            guard let sample = fitted else {
                if current.count > 1 { result.append(current) }
                current = []
                continue
            }
            current.append(sample)
        }
        if current.count > 1 { result.append(current) }
        return result
    }

    /// One reading around a sample: its offset in kernel widths and its value.
    private struct Neighbor {
        let x: Double
        let y: Double
        var weight: Double { exp(-0.5 * x * x) }
    }

    /// The weighted straight line through `nearby`, read at offset 0 and kept within the values
    /// it rests on; nil when they weigh less than `minimumWeight`.
    private static func fit(
        _ nearby: [Neighbor], at date: Date, minimumWeight: Double, bandDeviations: Double
    ) -> Sample? {
        var weightSum = 0.0
        var sumX = 0.0
        var sumY = 0.0
        var sumXX = 0.0
        var sumXY = 0.0
        for neighbor in nearby {
            let weight = neighbor.weight
            weightSum += weight
            sumX += weight * neighbor.x
            sumY += weight * neighbor.y
            sumXX += weight * neighbor.x * neighbor.x
            sumXY += weight * neighbor.x * neighbor.y
        }
        guard weightSum >= minimumWeight,
              let lowest = nearby.map(\.y).min(), let highest = nearby.map(\.y).max() else { return nil }
        let meanX = sumX / weightSum
        let meanY = sumY / weightSum
        let spreadX = sumXX / weightSum - meanX * meanX
        // All readings on (nearly) one day: no slope to fit, the mean is the value.
        let slope = spreadX > 1e-6 ? (sumXY / weightSum - meanX * meanY) / spreadX : 0
        let value = min(max(meanY - slope * meanX, lowest), highest)
        let squares = nearby.reduce(0.0) { total, neighbor in
            let residual = neighbor.y - (meanY + slope * (neighbor.x - meanX))
            return total + neighbor.weight * residual * residual
        }
        let spread = (squares / weightSum).squareRoot() * bandDeviations
        return Sample(date: date, value: value, low: value - spread, high: value + spread)
    }
}
