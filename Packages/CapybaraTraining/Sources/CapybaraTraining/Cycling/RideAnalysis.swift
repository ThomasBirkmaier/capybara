import Foundation

/// The overview after a ride (issue #473): everything the summary screen and the share image
/// show, computed from the ridden result, the planned segments and the 1 Hz recording. Nothing
/// here is stored; a ride is analysed again whenever it is shown.
///
/// - Efficiency: average power ÷ average heart rate over the work seconds (W per beat).
/// - Heart-rate decoupling: power/heart rate of the first half of the work seconds against the
///   second half, in percent; positive = the heart rate drifted up for the same power.
/// - Weighted power: the 30-second rolling mean, averaged in the fourth power
///   (`RideMetrics.normalizedPower`).
/// - Time in target per interval and overall, time in zones (power and heart rate), work in kJ.
/// - Heart-rate recovery: the drop in the first minute after each interval.
/// - Best efforts (issue #469): `RideBests`.
/// - Left/right balance (issue #495): per ride, per interval and as 10-second means
///   (`RideBalance`), only with two-sided power-meter pedals.
///
/// "Work seconds" are the intervals' seconds when the ride has intervals, else the whole ride.
nonisolated public enum RideAnalysis {

    /// From this share of time in target an interval counts as "in target" (green); below it
    /// shows yellow. Issue #1059: 90 % since seconds just outside the band count in part.
    public static let inTargetShare = 0.90
    /// A segment is an interval when its power target reaches this share of the ride's hardest.
    static let intervalShareOfHardest = 0.9
    /// Fewer paired seconds than this give no efficiency or decoupling.
    static let minimumPairedSeconds = 120
    /// A cadence drop of at least this many rpm from the first to the last third gets a hint.
    public static let cadenceFadeRPM = 5.0

    // MARK: - Types

    /// One planned interval as ridden.
    nonisolated public struct Interval: Equatable, Sendable {
        /// Index into the planned segments.
        public var index: Int
        public var name: String
        public var seconds: Int
        public var avgPower: Double?
        public var avgHeartRate: Double?
        public var avgCadence: Double?
        /// Share 0–1 of the interval's seconds inside its power target (else its heart-rate
        /// target); nil without either.
        public var inTarget: Double?
        /// The left leg's share of the power in percent (issue #495); nil without balance data.
        public var balanceLeft: Double?

        public var isInTarget: Bool { (inTarget ?? 0) >= RideAnalysis.inTargetShare }
    }

    /// One planned segment as drawn in the ride's trace: where it ran and its power target.
    nonisolated public struct Block: Equatable, Sendable {
        public var index: Int
        public var start: Int
        public var end: Int
        public var power: TargetCorridor.Range?
        public var isInterval: Bool
    }

    nonisolated public struct Summary: Equatable, Sendable {
        public var durationSeconds: Double
        /// Whether a recording backs the figures; a manual log has only what was typed in.
        public var isRecorded: Bool
        public var kilojoules: Double?
        /// Share 0–1 of the intervals' (else all segments') seconds inside the power target.
        public var inTarget: Double?

        public var avgPower: Double?
        public var weightedPower: Double?
        public var maxPower: Double?
        public var avgHeartRate: Double?
        public var maxHeartRate: Double?
        public var avgCadence: Double?
        /// Share 0–1 of the seconds inside the cadence target; nil without one.
        public var cadenceInTarget: Double?
        /// The cadence fell by at least `cadenceFadeRPM` from the first to the last third of the
        /// work seconds.
        public var cadenceFades: Bool

        /// Averages over the work seconds.
        public var workPower: Double?
        public var workHeartRate: Double?
        /// Average cadence over the work seconds, pedaling only (issue #474).
        public var workCadence: Double?
        public var efficiency: Double?
        public var decouplingPercent: Double?
        /// Average heart-rate drop in the minute after each interval, in bpm.
        public var heartRateRecovery: Double?

        public var intervals: [Interval]
        public var blocks: [Block]
        /// Issue #1144: `blocks` for drawing the power targets: split where the rider moved the
        /// efforts by hand, each part with the target that was in force.
        public var targetBlocks: [Block] = []
        /// Seconds per zone, index 0 = Z1; empty without the zone's reference (FTP, max HR).
        public var powerZoneSeconds: [Int]
        public var heartRateZoneSeconds: [Int]
        /// 10-second means for the trace.
        public var powerTrace: [Int?]
        public var heartRateTrace: [Int?]
        /// Meters ridden, from the trainer's recorded speed (issue #479); nil without one.
        public var distanceMeters: Double?
        /// The left leg's share of the power in percent over the pedaling seconds (issue #495);
        /// nil without balance data.
        public var balanceLeft: Double?
        /// The left share as 10-second means; empty without balance data.
        public var balanceTrace: [Double?] = []
        /// Best efforts over 5 s to 20 min and the held maximum heart rate (issue #469); empty
        /// without a recording.
        public var bests = RideBests.Bests()

        /// Intervals are worth listing from two on.
        public var hasIntervals: Bool { intervals.count >= 2 }

        /// The facts for the sentence under the balance chart; nil without balance data.
        public var balanceNote: RideBalance.Note? {
            balanceLeft.map { left in
                RideBalance.note(left: left, intervalShares: hasIntervals ? intervals.map(\.balanceLeft) : [])
            }
        }
        public var intervalsInTarget: Int { intervals.filter(\.isInTarget).count }
    }

    // MARK: - Summary

    /// The spans of the result's segments back to back, in recorded seconds.
    public static func spans(_ result: RideResult) -> [RideMetrics.Span] {
        var start = 0
        return result.segments.compactMap { segment in
            guard segment.seconds > 0 else { return nil }
            defer { start += segment.seconds }
            return RideMetrics.Span(
                index: segment.index, start: TimeInterval(start), end: TimeInterval(start + segment.seconds)
            )
        }
    }

    /// The planned segments that are intervals: those whose power target reaches 90 % of the
    /// hardest one's. A ride whose segments are all alike (or have no power target) has none.
    public static func intervalIndices(_ planned: [RideSegment]) -> Set<Int> {
        let midpoints = planned.map { segment in segment.power.map { ($0.lower + $0.upper) / 2 } }
        guard let hardest = midpoints.compactMap({ $0 }).max(), hardest > 0 else { return [] }
        let indices = Set(midpoints.indices.filter { (midpoints[$0] ?? 0) >= hardest * intervalShareOfHardest })
        return indices.count == planned.count ? [] : indices
    }

    /// The overview of `result` against `planned`, the targets it was ridden with. Issue #1144:
    /// `intervalPlan` are the targets without the efforts moved by hand, which say what the work
    /// intervals are; nil = `planned`. `effortShifts` say when such a move came during a segment.
    public static func summarize(
        result: RideResult, planned: [RideSegment], intervalPlan: [RideSegment]? = nil,
        samples: RideSamples?, profile: PowerProfile?, effortShifts: [RideMetrics.EffortShift] = []
    ) -> Summary {
        let spans = Self.spans(result)
        let intervalSet = intervalIndices(intervalPlan ?? planned)
        let blocks = spans.map { span in
            Block(
                index: span.index, start: Int(span.start), end: Int(span.end),
                power: planned.indices.contains(span.index) ? planned[span.index].power : nil,
                isInterval: intervalSet.contains(span.index)
            )
        }
        let intervals = result.segments.filter { intervalSet.contains($0.index) && $0.seconds > 0 }.map { segment in
            Interval(
                index: segment.index,
                name: planned.indices.contains(segment.index) ? planned[segment.index].name : "",
                seconds: segment.seconds,
                avgPower: segment.avgPower, avgHeartRate: segment.avgHeartRate, avgCadence: segment.avgCadence,
                inTarget: segment.timeInTarget?.power ?? segment.timeInTarget?.heartRate
            )
        }
        let targetSegments = intervalSet.isEmpty
            ? result.segments
            : result.segments.filter { intervalSet.contains($0.index) }
        var summary = Summary(
            durationSeconds: result.durationSeconds, isRecorded: samples?.hasValues == true,
            kilojoules: result.kilojoules,
            inTarget: targetShare(targetSegments, holds: HeartRateControl.holdSegments(planned)),
            avgPower: result.avgPower, weightedPower: result.normalizedPower, maxPower: result.maxPower,
            avgHeartRate: result.avgHeartRate, maxHeartRate: result.maxHeartRate,
            avgCadence: result.avgCadence,
            cadenceInTarget: weightedShare(result.segments) { $0.cadence },
            cadenceFades: false,
            intervals: intervals, blocks: blocks,
            powerZoneSeconds: [], heartRateZoneSeconds: [],
            powerTrace: [], heartRateTrace: []
        )
        summary.targetBlocks = blocks.flatMap { split($0, at: effortShifts) }
        guard let samples, samples.hasValues else { return summary }
        addSampleMetrics(
            to: &summary, samples: samples, blocks: blocks, hasIntervals: !intervalSet.isEmpty, profile: profile
        )
        return summary
    }

    /// `block` in parts, one per target in force (issue #1144): `block.power` is the last one, and the
    /// parts before it stand where each later shift had not moved them yet.
    private static func split(_ block: Block, at allShifts: [RideMetrics.EffortShift]) -> [Block] {
        let shifts = allShifts.filter { $0.segment == block.index && $0.second > block.start && $0.second < block.end }
        guard let power = block.power, !shifts.isEmpty else { return [block] }
        let cuts = [block.start] + shifts.map(\.second) + [block.end]
        return zip(cuts, cuts.dropFirst()).enumerated().compactMap { offset, part in
            guard part.1 > part.0 else { return nil }
            let later = shifts[offset...].reduce(0) { $0 + $1.watts }
            var piece = block
            piece.start = part.0
            piece.end = part.1
            piece.power = TargetCorridor.Range(power.lower - later, power.upper - later)
            return piece
        }
    }

    /// The metrics only recorded samples give: work averages, efficiency, decoupling, cadence
    /// fade, heart-rate recovery, zone times and the traces.
    private static func addSampleMetrics(
        to summary: inout Summary, samples: RideSamples, blocks: [Block], hasIntervals: Bool,
        profile: PowerProfile?
    ) {
        let workRanges = !hasIntervals
            ? [0..<samples.count]
            : blocks.filter(\.isInterval).map { min($0.start, samples.count)..<min($0.end, samples.count) }
        let work = workRanges.flatMap { Array($0) }
        let paired = work.compactMap { second -> (Int, Int)? in
            guard let power = samples.power[second], power > 0, let heartRate = samples.heartRate[second] else {
                return nil
            }
            return (power, heartRate)
        }
        summary.workPower = mean(work.compactMap { samples.power[$0] })
        summary.workHeartRate = mean(work.compactMap { samples.heartRate[$0] })
        summary.workCadence = mean(work.compactMap { samples.cadence[$0] }.filter { $0 > 0 })
        if paired.count >= minimumPairedSeconds {
            summary.efficiency = efficiency(paired)
            let half = paired.count / 2
            if let first = efficiency(Array(paired[..<half])), let second = efficiency(Array(paired[half...])),
               first > 0 {
                summary.decouplingPercent = (first - second) / first * 100
            }
        }
        summary.cadenceFades = cadenceFades(work.compactMap { samples.cadence[$0] }.filter { $0 > 0 })
        summary.heartRateRecovery = heartRateRecovery(
            samples.heartRate, intervalEnds: blocks.filter(\.isInterval).map(\.end)
        )
        summary.powerZoneSeconds = zoneSeconds(samples.power, zones: TrainingZones.powerZones(profile: profile))
        summary.heartRateZoneSeconds = zoneSeconds(
            samples.heartRate, zones: TrainingZones.heartRateZones(profile: profile)
        )
        summary.powerTrace = RideMetrics.tenSecondMeans(samples.power)
        summary.heartRateTrace = RideMetrics.tenSecondMeans(samples.heartRate)
        summary.distanceMeters = samples.distanceMeters
        addBalance(to: &summary, samples: samples, blocks: blocks)
        summary.bests = RideBests.bests(samples)
    }

    /// Issue #495: the left/right balance of the ride, each interval and the chart.
    private static func addBalance(to summary: inout Summary, samples: RideSamples, blocks: [Block]) {
        guard let left = RideBalance.leftShare(samples) else { return }
        summary.balanceLeft = left
        summary.balanceTrace = RideBalance.trace(samples)
        for offset in summary.intervals.indices {
            guard let block = blocks.first(where: { $0.index == summary.intervals[offset].index }) else { continue }
            summary.intervals[offset].balanceLeft = RideBalance.leftShare(samples, in: block.start..<block.end)
        }
    }

    // MARK: - Figures

    /// Average power ÷ average heart rate of the pairs; nil without heart rate.
    static func efficiency(_ paired: [(Int, Int)]) -> Double? {
        guard !paired.isEmpty else { return nil }
        let power = Double(paired.reduce(0) { $0 + $1.0 })
        let heartRate = Double(paired.reduce(0) { $0 + $1.1 })
        return heartRate > 0 ? power / heartRate : nil
    }

    /// The seconds-weighted share of the segments' values; nil when none has one.
    static func weightedShare(
        _ segments: [RideResult.Segment], _ value: (RideResult.TimeInTarget) -> Double?
    ) -> Double? {
        var seconds = 0
        var inside = 0.0
        for segment in segments where segment.seconds > 0 {
            guard let share = segment.timeInTarget.flatMap(value) else { continue }
            seconds += segment.seconds
            inside += share * Double(segment.seconds)
        }
        return seconds > 0 ? inside / Double(seconds) : nil
    }

    /// Issue #936: the seconds-weighted time in target: the power's, and in a segment the
    /// heart-rate hold worked in (`holds`) the heart rate's, since its watts followed the heart rate.
    static func targetShare(_ segments: [RideResult.Segment], holds: Set<Int>) -> Double? {
        var seconds = 0
        var inside = 0.0
        for segment in segments where segment.seconds > 0 {
            let share = holds.contains(segment.index)
                ? segment.timeInTarget?.heartRate : segment.timeInTarget?.power
            guard let share else { continue }
            seconds += segment.seconds
            inside += share * Double(segment.seconds)
        }
        return seconds > 0 ? inside / Double(seconds) : nil
    }

    /// The first third's average cadence at least `cadenceFadeRPM` above the last third's.
    static func cadenceFades(_ cadence: [Int]) -> Bool {
        let third = cadence.count / 3
        guard third >= 30, let first = mean(Array(cadence.prefix(third))),
              let last = mean(Array(cadence.suffix(third))) else { return false }
        return first - last >= cadenceFadeRPM
    }

    /// The average drop from the last 5 s of each interval to the 5 s a minute later; intervals
    /// ending less than a minute before the recording does are left out.
    static func heartRateRecovery(_ heartRate: [Int?], intervalEnds: [Int]) -> Double? {
        let drops = intervalEnds.compactMap { end -> Double? in
            guard end >= 5, end + 60 <= heartRate.count,
                  let atEnd = mean(heartRate[(end - 5)..<end].compactMap { $0 }),
                  let later = mean(heartRate[(end + 55)..<(end + 60)].compactMap { $0 }) else { return nil }
            return atEnd - later
        }
        return drops.isEmpty ? nil : drops.reduce(0, +) / Double(drops.count)
    }

    /// Seconds per zone of `zones` (`TrainingZones.powerZones` / `heartRateZones`); empty without
    /// zones.
    public static func zoneSeconds(_ series: [Int?], zones: [TrainingZones.Zone]) -> [Int] {
        guard !zones.isEmpty else { return [] }
        var seconds = Array(repeating: 0, count: zones.count)
        for value in series.compactMap({ $0 }) {
            if let zone = zones.last(where: { Double(value) >= $0.lower }) {
                seconds[zone.number - 1] += 1
            }
        }
        return seconds
    }

    static func mean(_ values: [Int]) -> Double? {
        values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
    }

    // MARK: - Headline

    /// The facts behind the one sentence at the top; the app words it.
    nonisolated public enum Headline: Equatable, Sendable {
        /// Every interval in target; `bestEfficiency` when this ride beat every earlier one.
        case allInTarget(intervals: Int, bestEfficiency: Bool)
        case someInTarget(inTarget: Int, intervals: Int)
        /// No intervals, the best efficiency of this unit so far.
        case bestEfficiency
        /// No intervals: the share of time in target, if the ride had targets.
        case steady(inTarget: Double?)
        /// Typed in by hand, nothing measured.
        case logged
    }

    /// `previousEfficiencies` are the earlier rides of the same unit.
    public static func headline(_ summary: Summary, previousEfficiencies: [Double]) -> Headline {
        guard summary.isRecorded else { return .logged }
        let best = summary.efficiency.map { efficiency in
            !previousEfficiencies.isEmpty && previousEfficiencies.allSatisfy { efficiency > $0 }
        } ?? false
        if summary.hasIntervals {
            let inTarget = summary.intervalsInTarget
            return inTarget == summary.intervals.count
                ? .allInTarget(intervals: inTarget, bestEfficiency: best)
                : .someInTarget(inTarget: inTarget, intervals: summary.intervals.count)
        }
        return best ? .bestEfficiency : .steady(inTarget: summary.inTarget)
    }

    // MARK: - Comparison

    /// One figure of this ride against the previous ride of the same unit.
    nonisolated public struct Delta: Equatable, Sendable {
        public var current: Double
        public var previous: Double
        public var change: Double { current - previous }

        public init?(_ current: Double?, _ previous: Double?) {
            guard let current, let previous else { return nil }
            self.current = current
            self.previous = previous
        }
    }

    nonisolated public struct Comparison: Equatable, Sendable {
        public var efficiency: Delta?
        /// Average heart rate over the work seconds.
        public var heartRate: Delta?
        public var decoupling: Delta?

        public var isEmpty: Bool { efficiency == nil && heartRate == nil && decoupling == nil }
    }

    public static func compare(_ current: Summary, with previous: Summary) -> Comparison {
        Comparison(
            efficiency: Delta(current.efficiency, previous.efficiency),
            heartRate: Delta(current.workHeartRate, previous.workHeartRate),
            decoupling: Delta(current.decouplingPercent, previous.decouplingPercent)
        )
    }
}
