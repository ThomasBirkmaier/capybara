import Foundation

extension InterchangeExport {
    /// The running FTP estimate in the profile (issue #712, `ThresholdEstimate`): the value with
    /// its range, what it rests on, and the steady segments it was worked out from, so it can be
    /// worked out again from the file alone.
    nonisolated public struct ThresholdEstimateRecord: Codable, Equatable, Sendable {
        public var watts: Int
        public var low: Int
        public var high: Int
        /// 95 % of the best 20 minutes of the last 90 days; absent without three such rides.
        public var floorWatts: Int?
        /// The estimate from the heart rate at steady power and its 80 % band, W to one decimal,
        /// with the rides behind it; absent while it doesn't count.
        public var heartRateWatts: Double?
        public var heartRateBand: Double?
        public var rides: Int?
        /// The LTHR the estimate is read at, and `true` when it is a share of the maximum heart
        /// rate instead of an entered (or, since #736, learned) one.
        public var thresholdHeartRate: Int?
        public var thresholdHeartRateAssumed: Bool?
        /// The power at an easy heart rate, from the same segments.
        public var aerobicHeartRate: Int?
        public var aerobicWatts: Int?
        /// The step the app offers the athlete; absent without one.
        public var proposedWatts: Int?
        /// The counted steady segments of the estimate's window and of the two weeks before it,
        /// oldest first; for an estimate carried over a gap, of the whole time it may reach back.
        public var segments: [ThresholdSegmentRecord]?
        /// Issue #736: the ride day whose estimate from the heart rate is carried forward over a
        /// gap; `heartRateBand` is then already widened for the weeks since.
        public var carriedFrom: Date?
        /// Issue #736: where `thresholdHeartRate` comes from: "entered", "learned" (from the hard
        /// ride on `thresholdHeartRateRide`) or "assumed" (a share of the maximum heart rate).
        public var thresholdHeartRateSource: String?
        public var thresholdHeartRateRide: Date?
    }

    /// One counted steady segment in `ThresholdEstimateRecord.segments`.
    nonisolated public struct ThresholdSegmentRecord: Codable, Equatable, Sendable {
        /// The start of the segment's ride.
        public var date: Date
        public var seconds: Int
        public var watts: Double
        public var heartRate: Double
    }
}

@MainActor extension InterchangeExport.ThresholdEstimateRecord {
    /// The record of `standing` at `now`; nil while the rides show nothing of the FTP.
    init?(_ standing: ThresholdEstimate.Standing, now: Date) {
        guard let current = standing.current else { return nil }
        // A carried estimate (#736) may reach back over the whole carry, today and two weeks ago.
        let days = ThresholdEstimate.windowDays + ThresholdEstimate.proposalLookbackDays
            + (current.carriedFrom == nil ? 0 : ThresholdEstimate.maximumCarryDays)
        let start = now.addingTimeInterval(-Double(days) * 86_400)
        let segments = standing.rides
            .filter { $0.date > start && $0.date <= now }
            .flatMap { ride in
                ride.segments.map {
                    InterchangeExport.ThresholdSegmentRecord(
                        date: ride.date, seconds: $0.seconds, watts: $0.watts, heartRate: $0.heartRate
                    )
                }
            }
        self.init(
            watts: current.watts, low: current.low, high: current.high, floorWatts: current.floorWatts,
            heartRateWatts: current.fromHeartRate.map { ($0.watts * 10).rounded() / 10 },
            heartRateBand: current.fromHeartRate.map { ($0.band * 10).rounded() / 10 },
            rides: current.fromHeartRate?.rides,
            thresholdHeartRate: standing.thresholdHeartRate,
            thresholdHeartRateAssumed: standing.assumesThresholdHeartRate ? true : nil,
            aerobicHeartRate: standing.aerobicWatts == nil ? nil : standing.aerobicHeartRate,
            aerobicWatts: standing.aerobicWatts,
            proposedWatts: standing.proposal?.proposed,
            segments: segments.isEmpty ? nil : segments,
            carriedFrom: current.carriedFrom,
            thresholdHeartRateSource: standing.thresholdHeartRateSource.map { Self.name($0) },
            thresholdHeartRateRide: standing.thresholdHeartRateSource.flatMap { source -> Date? in
                if case .learned(let date) = source { return date }
                return nil
            }
        )
    }

    private static func name(_ source: ThresholdEstimate.HeartRateSource) -> String {
        switch source {
        case .entered: "entered"
        case .learned: "learned"
        case .assumed: "assumed"
        }
    }
}
