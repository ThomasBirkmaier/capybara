import Foundation

/// A stretch of a ride at an even power with the heart rate it settled at (issue #712): one
/// measurement of "this many watts cost this many beats". The running FTP estimate
/// (`ThresholdEstimate`) reads them instead of best efforts, since rides held below the limit say
/// nothing about the limit through their bests, but a lot through their heart rate.
nonisolated public struct SteadySegment: Codable, Equatable, Sendable {
    /// The second of the ride it starts at.
    public var start: Int
    public var seconds: Int
    /// Mean power, W, to one decimal.
    public var watts: Double
    /// The heart rate it settled at, bpm, to one decimal: the mean of the last
    /// `SteadySegments.heartRateSeconds` seconds, read no later than
    /// `SteadySegments.settledSeconds` into the segment, so a long segment's drift stays out.
    public var heartRate: Double
    /// Mean power of the ride before the segment, W, to one decimal; 0 at the ride's start.
    public var wattsBefore: Double

    public init(start: Int, seconds: Int, watts: Double, heartRate: Double, wattsBefore: Double = 0) {
        self.start = start
        self.seconds = seconds
        self.watts = watts
        self.heartRate = heartRate
        self.wattsBefore = wattsBefore
    }
}

/// Finds a ride's steady segments in its per-second power and heart rate, and picks the ones the
/// FTP estimate reads. The rules are written down in `docs/interchange/calculation-rules.md`.
nonisolated public enum SteadySegments {
    /// Power is smoothed over this many seconds, centred, before it is compared.
    public static let smoothingSeconds = 30
    /// Below this smoothed power no segment starts, W.
    public static let minimumWatts = 80.0
    /// A segment lasts while the smoothed power stays within this of the segment's mean so far:
    /// the larger of the two.
    public static let toleranceWatts = 6.0
    public static let toleranceShare = 0.04
    public static let minimumSeconds = 360
    /// Where no segment of `minimumSeconds` starts, the search moves on by this.
    public static let searchStride = 30
    /// The heart rate needs this long to follow the power; it must be there for
    /// `heartRateCoverage` of the seconds after it.
    public static let settlingSeconds = 180
    public static let heartRateCoverage = 0.9
    /// A heart rate at or below this is a dropout.
    public static let lowestHeartRate = 40
    public static let heartRateSeconds = 60
    public static let settledSeconds = 1_200

    /// Later than this into a ride, fatigue and heat raise the heart rate at a given power.
    public static let latestStart = 3_600
    /// A segment this far below an earlier one of the ride is a recovery, with the heart rate
    /// still up from the effort before.
    public static let recoveryShare = 0.9
    /// From this second on, a segment the ride was ridden harder before (by `harderBeforeShare`)
    /// doesn't count either.
    public static let warmUpSeconds = 300
    public static let harderBeforeShare = 1.1

    /// The steady segments of a ride, in order. A second without power counts as 0 W.
    public static func find(power: [Int?], heartRate: [Int?]) -> [SteadySegment] {
        let count = min(power.count, heartRate.count)
        guard count >= minimumSeconds else { return [] }
        var sums = [0.0]
        sums.reserveCapacity(count + 1)
        for watts in power.prefix(count) {
            sums.append((sums.last ?? 0) + Double(watts ?? 0))
        }
        let half = smoothingSeconds / 2
        func smoothed(_ second: Int) -> Double {
            let lower = max(0, second - half)
            let upper = min(count, second + half)
            return (sums[upper] - sums[lower]) / Double(upper - lower)
        }
        var segments: [SteadySegment] = []
        var start = 0
        while start < count {
            let first = smoothed(start)
            guard first >= minimumWatts else {
                start += 1
                continue
            }
            var total = first
            var end = start + 1
            while end < count {
                let mean = total / Double(end - start)
                let value = smoothed(end)
                if abs(value - mean) > max(toleranceWatts, toleranceShare * mean) { break }
                total += value
                end += 1
            }
            guard end - start >= minimumSeconds else {
                start += searchStride
                continue
            }
            if let settled = settledHeartRate(heartRate, from: start, to: end) {
                segments.append(SteadySegment(
                    start: start, seconds: end - start,
                    watts: rounded((sums[end] - sums[start]) / Double(end - start)),
                    heartRate: rounded(settled),
                    wattsBefore: start > 0 ? rounded(sums[start] / Double(start)) : 0
                ))
            }
            start = end
        }
        return segments
    }

    /// The heart rate the segment `start..<end` settled at; nil when the strap dropped out.
    private static func settledHeartRate(_ heartRate: [Int?], from start: Int, to end: Int) -> Double? {
        func beats(_ range: Range<Int>) -> [Int] {
            heartRate[range].compactMap { $0 }.filter { $0 > lowestHeartRate }
        }
        let settled = (start + settlingSeconds)..<end
        guard Double(beats(settled).count) > heartRateCoverage * Double(settled.count) else { return nil }
        let readAt = start + min(end - start, settledSeconds)
        let last = beats((readAt - heartRateSeconds)..<readAt)
        guard !last.isEmpty else { return nil }
        return Double(last.reduce(0, +)) / Double(last.count)
    }

    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    /// The segments of one ride the estimate reads: early enough, not a recovery after a harder
    /// segment, and not ridden clearly harder before.
    public static func counted(_ segments: [SteadySegment]) -> [SteadySegment] {
        var highest = 0.0
        var result: [SteadySegment] = []
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let isRecovery = segment.watts < recoveryShare * highest
            let wasHarderBefore = segment.start > warmUpSeconds
                && segment.wattsBefore > harderBeforeShare * segment.watts
            highest = max(highest, segment.watts)
            if segment.start < latestStart, !isRecovery, !wasHarderBefore {
                result.append(segment)
            }
        }
        return result
    }
}
