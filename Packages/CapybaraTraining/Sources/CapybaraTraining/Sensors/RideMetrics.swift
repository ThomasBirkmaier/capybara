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

    /// Issue #1144: the rider moved the running segment's target by `watts` at ridden second `second`.
    nonisolated public struct EffortShift: Equatable, Sendable {
        public var segment: Int
        public var second: Int
        public var watts: Double

        public init(segment: Int, second: Int, watts: Double) {
            self.segment = segment
            self.second = second
            self.watts = watts
        }
    }

    /// The figures of each span against its planned segment's targets. Issue #852: `planned`
    /// holds each segment with the heart-rate brake's final cut (`brakeSteps`); the power of each
    /// second is judged against the cut in force at that second, so the time before a step counts
    /// against the target the trainer held then. Issue #1144: the same for the efforts moved by hand
    /// (`effortShifts`), and the seconds in which the legs or the trainer settle on the new target
    /// aren't judged, as at a segment's start.
    public static func segments(
        _ samples: RideSamples, spans: [Span], planned: [RideSegment], brakeSteps: [RideFormChange] = [],
        effortShifts: [EffortShift] = []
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
            // Issue #936: the watts of a hold segment followed the heart rate, so only the heart
            // rate is judged there.
            let inTarget = RideResult.TimeInTarget(
                power: share(
                    Array(samples.power[range]), in: segment?.holdsHeartRate == true ? nil : segment?.power,
                    metric: .power,
                    shifts: targetShifts(
                        brakeSteps: brakeSteps, effortShifts: effortShifts, segment: span.index, seconds: range
                    ),
                    changedAt: effortShifts.filter { $0.segment == span.index && $0.second > lower }
                        .map { $0.second - lower }
                ),
                cadence: share(Array(samples.cadence[range]), in: segment?.cadence, metric: .cadence),
                heartRate: share(Array(samples.heartRate[range]), in: segment?.heartRate, metric: .heartRate)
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

    /// Issue #1059: a power second counts with the mean of its last 3 seconds, so a swing of
    /// 2 seconds above and 2 below the target shows instead of being smoothed away (the ride
    /// screen's 5-second mean would hide it).
    public static let judgedPowerWindow = 3
    /// Issue #1059: beyond the band a power second's credit falls off linearly and is gone at this
    /// share of the band's midpoint…
    public static let powerCreditFade = 0.10
    /// …and at least this many watts beyond the band.
    public static let minimumPowerCreditFade = 10.0

    /// The time in target (0–1) of a segment; nil without a target or without values. `seconds`
    /// is the segment's series, one entry per second, nil where the sensor gave none.
    ///
    /// The first seconds, while the legs or the trainer settle on the new target, are left out
    /// (power 5, cadence 3, heart rate none), and each later second counts with the mean of its
    /// last few seconds after that start (power 3, cadence 3, heart rate 1), so the ramp never
    /// reaches into a judged second. The band is the one the ride screen shows (issue #847: a
    /// power target planned as one value gets ±5 %, `Range.displayed(for:)`).
    ///
    /// Issue #1059: a power second inside the band counts in full and one outside counts less the
    /// farther it lies, down to nothing at `powerCreditFade` of the target (at least
    /// `minimumPowerCreditFade` W) beyond the band; so a few watts off costs little, a steady miss
    /// or a swing around the target costs much. Cadence and heart rate count in or out. A segment
    /// with no second left to judge counts its mean once.
    ///
    /// Issue #852: `shifts`, one per second when given, moves the band of that second by so many
    /// units (the heart-rate brake's cut then, against its final cut). Issue #1144: after each
    /// second of `changedAt` the settling seconds are left out again.
    static func share(
        _ seconds: [Int?], in target: TargetCorridor.Range?, metric: TargetCorridor.Metric,
        shifts: [Double]? = nil, changedAt: [Int] = []
    ) -> Double? {
        guard let target, let overall = mean(seconds.compactMap { $0 }) else { return nil }
        let band = target.displayed(for: metric)
        let shifts = shifts.flatMap { $0.count == seconds.count ? $0 : nil }
        let smoothing = max(1, Int(metric.smoothingWindow.rounded()))
        let settle = smoothing > 1 ? smoothing : 0
        let window = metric == .power ? judgedPowerWindow : smoothing
        let fade = max(band.midpoint * powerCreditFade, minimumPowerCreditFade)
        func credit(_ value: Double, shift: Double) -> Double {
            let lower = band.lower + shift
            let upper = band.upper + shift
            guard metric == .power else { return value >= lower && value <= upper ? 1 : 0 }
            let miss = value < lower ? lower - value : max(0, value - upper)
            return max(0, 1 - miss / fade)
        }
        var judged = 0
        var total = 0.0
        for second in seconds.indices where second >= settle && seconds[second] != nil {
            guard !changedAt.contains(where: { (0..<settle).contains(second - $0) }) else { continue }
            let recent = seconds[max(settle, second - window + 1)...second].compactMap { $0 }
            guard let value = mean(recent) else { continue }
            judged += 1
            total += credit(value, shift: shifts?[second] ?? 0)
        }
        guard judged > 0 else { return credit(overall, shift: 0) }
        return total / Double(judged)
    }

    /// Issue #852: per recorded second of `seconds` in segment `segment`, the brake's cut in force
    /// then minus its final cut; nil without brake steps in the segment.
    static func brakeShifts(_ steps: [RideFormChange], segment: Int, seconds: Range<Int>) -> [Double]? {
        let own = steps.filter { $0.segment == segment && $0.isBrakeStep }
        guard !own.isEmpty else { return nil }
        let final = own.compactMap(\.watts).reduce(0, +)
        return seconds.map { second in
            let then = own.filter { $0.second <= second }.compactMap(\.watts).reduce(0, +)
            return Double(then - final)
        }
    }

    /// The brake's shifts and, issue #1144, those of the efforts moved by hand, added up: what the
    /// target of each second lay above the segment's final one; nil without either.
    static func targetShifts(
        brakeSteps: [RideFormChange], effortShifts: [EffortShift], segment: Int, seconds: Range<Int>
    ) -> [Double]? {
        let brake = brakeShifts(brakeSteps, segment: segment, seconds: seconds)
        let own = effortShifts.filter { $0.segment == segment }
        guard !own.isEmpty else { return brake }
        return seconds.enumerated().map { offset, second in
            let stillToCome = own.filter { $0.second > second }.reduce(0) { $0 + $1.watts }
            return (brake?[offset] ?? 0) - stillToCome
        }
    }

    /// 10-second means for the export (`cycling.result.samples`), nil where a bucket holds no value.
    public static func tenSecondMeans(_ series: [Int?]) -> [Int?] {
        stride(from: 0, to: series.count, by: 10).map { start in
            let bucket = series[start..<min(start + 10, series.count)].compactMap { $0 }
            return mean(bucket).map { Int($0.rounded()) }
        }
    }
}
