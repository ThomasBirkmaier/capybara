import Foundation

/// The small graph on each ride metric card (issue #466): the last five minutes of one metric,
/// read straight from the ride's 1 Hz recording (`RideSamples`) as 5-second means, plus the
/// graph's vertical scale. Pure, so the view only draws.
nonisolated public enum RideMetricHistory {
    /// Five minutes.
    public static let windowSeconds = 300
    /// One point per five seconds.
    public static let stepSeconds = 5

    /// The window ending at ridden second `endSecond` (exclusive), oldest point first, always
    /// `windowSeconds / stepSeconds` points. A point is the mean of the bucket's recorded values,
    /// nil where the bucket has none or lies before the ride's start — the view breaks the line
    /// there. The newest bucket may be partial.
    public static func points(
        _ values: [Int?], endingAt endSecond: Int,
        window: Int = windowSeconds, step: Int = stepSeconds
    ) -> [Double?] {
        guard window > 0, step > 0 else { return [] }
        let bucketCount = (window + step - 1) / step
        let end = max(0, endSecond)
        return (0..<bucketCount).map { bucket in
            // Bucket 0 is the oldest; the last bucket ends at `end`.
            let bucketEnd = end - (bucketCount - 1 - bucket) * step
            let bucketStart = bucketEnd - step
            let lower = max(0, bucketStart)
            let upper = min(values.count, bucketEnd)
            guard lower < upper else { return nil }
            let recorded = values[lower..<upper].compactMap { $0 }
            guard !recorded.isEmpty else { return nil }
            return Double(recorded.reduce(0, +)) / Double(recorded.count)
        }
    }

    /// The points as a centered five-point mean (issues #481, #836), so the line reads as a calm
    /// curve: each point averages itself with up to two recorded neighbours on either side,
    /// stopping at a gap. Gaps stay gaps, and a lone point stays as it is.
    public static func smoothed(_ points: [Double?]) -> [Double?] {
        points.indices.map { index in
            guard let value = points[index] else { return nil }
            var sum = value
            var count = 1.0
            for direction in [-1, 1] {
                for distance in 1...2 {
                    let neighbour = index + direction * distance
                    guard points.indices.contains(neighbour), let other = points[neighbour] else { break }
                    sum += other
                    count += 1
                }
            }
            return sum / count
        }
    }

    /// The vertical range of a graph: covers every point and the target corridor, at least
    /// `minimumSpan` × 3 wide, with 15 % headroom on both sides, never below 0. Nil without
    /// anything to show.
    public static func scale(
        points: [Double?], corridor: TargetCorridor.Range?, minimumSpan: Double
    ) -> ClosedRange<Double>? {
        var values = points.compactMap { $0 }
        if let corridor { values += [corridor.lower, corridor.upper] }
        guard let low = values.min(), let high = values.max() else { return nil }
        let span = max(high - low, minimumSpan * 3)
        let center = (low + high) / 2
        let half = span / 2 * 1.15
        var lower = center - half
        var upper = center + half
        if lower < 0 {
            upper -= lower
            lower = 0
        }
        return lower...upper
    }

    /// The vertical position of `value` in `scale`, 0 = bottom, 1 = top, clamped.
    public static func fraction(of value: Double, in scale: ClosedRange<Double>) -> Double {
        let span = scale.upperBound - scale.lowerBound
        guard span > 0 else { return 0.5 }
        return min(1, max(0, (value - scale.lowerBound) / span))
    }
}
