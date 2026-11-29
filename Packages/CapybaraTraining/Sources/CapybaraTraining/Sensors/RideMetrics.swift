import Foundation

/// The measured key figures of a ride (issue #449), from its 1 Hz recording: average,
/// normalized and maximum power, work in kJ, average cadence, average and maximum heart rate —
/// and per segment the averages and the share of time spent inside the planned targets.
nonisolated public enum RideMetrics {

    nonisolated public struct Totals: Equatable, Sendable {
        public var avgPower: Double?
        public var normalizedPower: Double?
        public var maxPower: Double?
        public var kilojoules: Double?
        /// Average over the pedaling seconds (cadence > 0).
        public var avgCadence: Double?
        public var avgHeartRate: Double?
        public var maxHeartRate: Double?

        public init(
            avgPower: Double? = nil, normalizedPower: Double? = nil, maxPower: Double? = nil,
            kilojoules: Double? = nil, avgCadence: Double? = nil, avgHeartRate: Double? = nil,
            maxHeartRate: Double? = nil
        ) {
            self.avgPower = avgPower
            self.normalizedPower = normalizedPower
            self.maxPower = maxPower
            self.kilojoules = kilojoules
            self.avgCadence = avgCadence
            self.avgHeartRate = avgHeartRate
            self.maxHeartRate = maxHeartRate
        }

        /// The figures a recorded result stores; nil for a manual log.
        public init?(recorded result: RideResult) {
            guard result.source == .trainer else { return nil }
            self.init(
                avgPower: result.avgPower, normalizedPower: result.normalizedPower, maxPower: result.maxPower,
                kilojoules: result.kilojoules, avgCadence: result.avgCadence,
                avgHeartRate: result.avgHeartRate, maxHeartRate: result.maxHeartRate
            )
        }
    }

    /// The window of the normalized-power rolling mean.
    public static let normalizedPowerWindow = 30

    public static func totals(_ samples: RideSamples) -> Totals {
        let power = samples.power.compactMap { $0 }
        let cadence = samples.cadence.compactMap { $0 }.filter { $0 > 0 }
        let heartRate = samples.heartRate.compactMap { $0 }
        return Totals(
            avgPower: mean(power),
            normalizedPower: normalizedPower(power),
            maxPower: power.max().map(Double.init),
            kilojoules: power.isEmpty ? nil : Double(power.reduce(0, +)) / 1_000,
            avgCadence: mean(cadence),
            avgHeartRate: mean(heartRate),
            maxHeartRate: heartRate.max().map(Double.init)
        )
    }

    /// Normalized power: the fourth root of the mean fourth power of the 30-second rolling mean.
    /// Gaps are left out (the series is the recorded seconds back to back); nil under 30 seconds.
    public static func normalizedPower(_ power: [Int]) -> Double? {
        let window = normalizedPowerWindow
        guard power.count >= window else { return nil }
        var sum = power.prefix(window).reduce(0, +)
        var fourth = pow(Double(sum) / Double(window), 4)
        var rolling = 1
        for index in window..<power.count {
            sum += power[index] - power[index - window]
            fourth += pow(Double(sum) / Double(window), 4)
            rolling += 1
        }
        return pow(fourth / Double(rolling), 0.25)
    }

    static func mean(_ values: [Int]) -> Double? {
        values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
    }

    // MARK: - Segments

    /// The span of one segment as ridden, in elapsed seconds.
    nonisolated public struct Span: Equatable, Sendable {
        public var index: Int
        public var start: TimeInterval
        public var end: TimeInterval
    }

    /// Every segment the ride reached by `elapsed`: its ended laps, then the running one up to
    /// `elapsed`. Segments never reached have no span.
    public static func spans(planned: [Int], skips: [TimeInterval], endedAt elapsed: TimeInterval) -> [Span] {
        let position = RideTimeline.position(planned: planned, skips: skips, at: elapsed)
        var spans = position.laps.map { Span(index: $0.index, start: $0.start, end: $0.end) }
        if !position.isFinished, elapsed > position.segmentStart {
            spans.append(Span(index: position.index, start: position.segmentStart, end: elapsed))
        }
        return spans
    }

    nonisolated public struct SegmentFigures: Equatable, Sendable {
        public var index: Int
        public var avgPower: Double?
        public var avgCadence: Double?
        public var avgHeartRate: Double?
        public var timeInTarget: RideResult.TimeInTarget?
        public var modeUsed: RideResult.ModeUsed?
    }

    /// The figures of each span against its planned segment's targets.
    public static func segments(
        _ samples: RideSamples, spans: [Span], planned: [RideSegment]
    ) -> [SegmentFigures] {
        spans.map { span in
            let lower = max(0, Int(span.start.rounded(.down)))
            let upper = min(samples.count, Int(span.end.rounded(.down)))
            let range = lower < upper ? lower..<upper : 0..<0
            let power = samples.power[range].compactMap { $0 }
            let cadence = samples.cadence[range].compactMap { $0 }
            let heartRate = samples.heartRate[range].compactMap { $0 }
            let erg = samples.erg[range].compactMap { $0 }
            let segment = planned.indices.contains(span.index) ? planned[span.index] : nil
            let inTarget = RideResult.TimeInTarget(
                power: share(power, in: segment?.power),
                cadence: share(cadence, in: segment?.cadence),
                heartRate: share(heartRate, in: segment?.heartRate)
            )
            return SegmentFigures(
                index: span.index,
                avgPower: mean(power),
                avgCadence: mean(cadence.filter { $0 > 0 }),
                avgHeartRate: mean(heartRate),
                timeInTarget: inTarget.isEmpty ? nil : inTarget,
                modeUsed: modeUsed(erg)
            )
        }
    }

    /// ERG when every known second held a target, free when none did, nil without any.
    static func modeUsed(_ erg: [Bool]) -> RideResult.ModeUsed? {
        guard !erg.isEmpty else { return nil }
        if erg.allSatisfy({ $0 }) { return .erg }
        return erg.contains(true) ? .mixed : .free
    }

    /// The share (0–1) of `values` inside `target`; nil without a target or without values.
    static func share(_ values: [Int], in target: TargetCorridor.Range?) -> Double? {
        guard let target, !values.isEmpty else { return nil }
        let inside = values.filter { target.contains(Double($0)) }.count
        return Double(inside) / Double(values.count)
    }

    /// 10-second means for the export (`cycling.result.samples`), nil where a bucket holds no value.
    public static func tenSecondMeans(_ series: [Int?]) -> [Int?] {
        stride(from: 0, to: series.count, by: 10).map { start in
            let bucket = series[start..<min(start + 10, series.count)].compactMap { $0 }
            return mean(bucket).map { Int($0.rounded()) }
        }
    }
}
