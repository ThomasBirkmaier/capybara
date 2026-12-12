import Foundation

/// What the heart-rate brake (#852, `HeartRateBrake`) and the heart-rate hold (#936,
/// `HeartRateHold`) share: where the ride is, the 60-second mean heart rate they judge, and the
/// watts their steps moved a segment by. Both store each step as a `RideFormChange` with `watts`.
nonisolated public enum HeartRateControl {

    public static let meanSeconds = 60
    public static let minimumMeanSamples = 45
    public static let stepWatts = 5

    /// Where the ride is: segment `index` as planned (`planned`, without brake or hold steps),
    /// ridden in `mode`, `intoSegment` seconds in; `second` is the recorded ride second.
    nonisolated public struct Position: Equatable, Sendable {
        public var planned: RideSegment
        public var index: Int
        public var mode: RideSegment.Mode
        public var intoSegment: Int
        public var second: Int

        public init(planned: RideSegment, index: Int, mode: RideSegment.Mode, intoSegment: Int, second: Int) {
            self.planned = planned
            self.index = index
            self.mode = mode
            self.intoSegment = intoSegment
            self.second = second
        }
    }

    /// The 60-second mean heart rate before ride second `second`; nil with fewer than
    /// `minimumMeanSamples` values in it.
    public static func meanHeartRate(_ samples: RideSamples, before second: Int) -> Double? {
        let end = min(second, samples.heartRate.count)
        let start = max(0, end - meanSeconds)
        guard end > start else { return nil }
        let values = samples.heartRate[start..<end].compactMap { $0 }
        guard values.count >= minimumMeanSamples else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    /// Whether `value(end)` was there and met `condition` at every second `end` of the last
    /// `seconds` up to `second`; false as soon as one is missing.
    static func held(
        for seconds: Int, before second: Int, value: (Int) -> Double?, _ condition: (Double) -> Bool
    ) -> Bool {
        guard second - seconds >= 0 else { return false }
        for end in (second - seconds)...second {
            guard let current = value(end), condition(current) else { return false }
        }
        return true
    }

    /// The net watts the steps of segment `index` moved its target by.
    public static func watts(in changes: [RideFormChange], segment index: Int) -> Int {
        changes.filter { $0.segment == index }.compactMap(\.watts).reduce(0, +)
    }

    /// The indices of `segments` the heart-rate hold works in by plan (`RideSegment.holdsHeartRate`).
    public static func holdSegments(_ segments: [RideSegment]) -> Set<Int> {
        Set(segments.indices.filter { segments[$0].holdsHeartRate })
    }
}
