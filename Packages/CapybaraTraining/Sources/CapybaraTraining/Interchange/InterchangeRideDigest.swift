import Foundation

/// Issue #856: one exported ride boiled down for the MCP server's `ride_history`: its work
/// intervals against the targets ridden, the intervals grouped into series, and the ride's own
/// counts. Pure, from the exported plan and result alone (`InterchangeCyclingSession`), so the
/// server never rebuilds a day.
///
/// - Work intervals are the app's (`RideAnalysis.intervalIndices`) over the targets before any
///   change by hand (`InterchangeCyclingSession.segmentsBeforeEfforts`, issue #1144): segments
///   whose power target reaches 90 % of the hardest one's. An interval left out (no ridden seconds)
///   stays in its series as not done; the counts of the ride (`intervalCount`, `intervalsInTarget`)
///   are the app's, over ridden ones.
/// - A series is a run of work intervals one after the other with the same length and the same
///   target as written, each two separated by the same recovery (the segments in between, by
///   length and target). A 30/15 ride of three sets is three series of ten; warm-up, cool-down and
///   the rest between sets belong to no series.
nonisolated public struct InterchangeRideDigest: Equatable, Sendable {

    /// One planned work interval as ridden.
    nonisolated public struct Interval: Equatable, Sendable {
        /// Index into the planned segments.
        public var index: Int
        /// 1-based number of its series.
        public var series: Int
        public var plannedSeconds: Int
        public var seconds: Int
        public var skipped: Bool
        /// The ridden target: ERG watts, else the middle of the power range; the mean over its seconds
        /// when the rider moved it by hand while it ran (issue #1144).
        public var targetWatts: Int?
        public var avgPower: Double?
        public var avgHeartRate: Double?
        public var avgCadence: Double?
        /// Share 0–1 of its seconds in the power target, else the heart-rate target.
        public var inTarget: Double?
        public var modeUsed: InterchangeCyclingSession.ModeUsed?

        /// Ridden for some seconds and not skipped.
        public var isDone: Bool { seconds > 0 && !skipped }
    }

    /// Work intervals of one series, summed up.
    nonisolated public struct Series: Equatable, Sendable {
        public var number: Int
        public var plannedSeconds: Int
        public var planned: Int
        public var done: Int
        /// The lowest and highest ridden target; they differ after a form change or a brake step.
        public var targetWatts: ClosedRange<Int>?
        /// Seconds-weighted mean of the intervals' power.
        public var avgPower: Double?
        public var minPower: Double?
        public var maxPower: Double?
        /// The heart rate of the first and of the last interval that has one.
        public var firstHeartRate: Double?
        public var lastHeartRate: Double?
        public var avgCadence: Double?
        public var inTarget: Double?
        /// How the trainer rode the intervals, each mode once, in order.
        public var modes: [InterchangeCyclingSession.ModeUsed]
        /// Seconds-weighted means over the recoveries between the series' intervals.
        public var restPower: Double?
        public var restHeartRate: Double?
    }

    public var intervals: [Interval]
    public var series: [Series]
    /// Share 0–1 of the work intervals' seconds (without intervals, of every segment's) in the
    /// power target (in a segment the heart-rate hold worked in, #936: the heart-rate target), as
    /// `RideAnalysis.Summary.inTarget`.
    public var inTarget: Double?
    /// The work intervals with ridden seconds, and those at least `RideAnalysis.inTargetShare` in
    /// target, as the app counts them.
    public var intervalCount: Int
    public var intervalsInTarget: Int
    public var skippedSegments: Int
    /// Segments planned in ERG that were ridden partly or wholly free.
    public var ergOverrides: Int
    /// The deepest cut of the heart-rate brake in force in one segment, in W (0 or negative);
    /// the heart-rate hold's segments (#936) are left out.
    public var brakeWatts: Int
    /// Issue #1144: how the rider moved the efforts by hand, in order; empty without a move. One that
    /// was replaced before any effort ran under it is left out.
    public var effortSteps: [EffortStep]

    /// The rider moved the running and every coming effort to `percent` of the plan (0 = back to it).
    nonisolated public struct EffortStep: Equatable, Sendable {
        /// The ridden second of the tap.
        public var second: Int
        public var percent: Int
        /// The first work interval it counts for, 1-based among `intervals`; nil when none follows
        /// (a steady ride).
        public var interval: Int?
        /// The tap came while an effort ran, not in a recovery before one.
        public var duringEffort: Bool
        /// The target of the first effort it counts for, as planned and as moved.
        public var plannedWatts: Int?
        public var targetWatts: Int?
    }

    /// The digest of a ridden session; nil without a result.
    public init?(_ session: InterchangeCyclingSession) {
        guard let result = session.result else { return nil }
        let written = InterchangeRidePlan.segments(from: session)
        let ridden = session.riddenSegments
        let results = Dictionary(result.segments.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        let beforeEfforts = session.segmentsBeforeEfforts
        let workSet = RideAnalysis.intervalIndices(beforeEfforts)
        let work = ridden.indices.filter { workSet.contains($0) }
        let numbers = Self.seriesNumbers(work, written: written)
        let changes = (result.formChanges ?? []).map(\.rideFormChange)
        let meanTargets = Self.meanTargets(
            ridden, results: result.segments,
            shifts: RideEfforts.shifts(changes) { session.resolvedSegments(changes: $0) }
        )
        let rows = zip(work, numbers).map { index, number in
            let segment = results[index]
            return Interval(
                index: index, series: number, plannedSeconds: written[index].seconds,
                seconds: segment?.actualSeconds ?? 0, skipped: segment?.skipped ?? false,
                targetWatts: meanTargets[index] ?? RiddenSegments.targetWatts(ridden[index]),
                avgPower: segment?.avgPower, avgHeartRate: segment?.avgHeartRate, avgCadence: segment?.avgCadence,
                inTarget: segment?.timeInTarget?.power ?? segment?.timeInTarget?.heartRate,
                modeUsed: segment?.modeUsed
            )
        }
        intervals = rows
        series = Self.series(rows, work: work, results: results)
        let targetSegments = workSet.isEmpty ? result.segments : result.segments.filter { workSet.contains($0.index) }
        let holds = HeartRateControl.holdSegments(ridden)
        inTarget = Self.weighted(targetSegments.map {
            ($0.actualSeconds, holds.contains($0.index) ? $0.timeInTarget?.heartRate : $0.timeInTarget?.power)
        })
        let riddenRows = rows.filter { $0.seconds > 0 }
        intervalCount = riddenRows.count
        intervalsInTarget = riddenRows.filter { ($0.inTarget ?? 0) >= RideAnalysis.inTargetShare }.count
        skippedSegments = result.segments.filter(\.skipped).count
        ergOverrides = result.segments.filter { segment in
            ridden.indices.contains(segment.index) && ridden[segment.index].mode == .erg
                && (segment.modeUsed == .free || segment.modeUsed == .mixed)
        }.count
        brakeWatts = ridden.indices.filter { !holds.contains($0) }
            .map { HeartRateBrake.cut(in: changes, segment: $0) }.min() ?? 0
        effortSteps = Self.effortSteps(changes, work: work) { session.resolvedSegments(changes: $0) }
    }

    // MARK: - Efforts moved by hand

    /// The moves that some effort ran under and that changed something, against the plan with the
    /// form changes but without the heart-rate brake's cuts, as the ride screen counted them.
    private static func effortSteps(
        _ changes: [RideFormChange], work: [Int], resolve: ([RideFormChange]) -> [RideSegment]
    ) -> [EffortStep] {
        let form = changes.filter { !$0.isBrakeStep && !$0.isEffortChange }
        let planned = resolve(form)
        let moves = changes.filter(\.isEffortChange)
        var steps: [EffortStep] = []
        for (offset, move) in moves.enumerated() {
            guard let percent = move.effortPercent, let moved = move.effortSegments, let first = moved.min() else {
                continue
            }
            // The next tap came before the first of these efforts began.
            if offset + 1 < moves.count, moves[offset + 1].segment < first { continue }
            guard percent != steps.last?.percent ?? 0 else { continue }
            let interval = work.firstIndex { $0 >= first && moved.contains($0) }
            let shown = interval.map { work[$0] } ?? first
            let target = resolve(form + [move])
            steps.append(EffortStep(
                second: move.second, percent: percent, interval: interval.map { $0 + 1 },
                duringEffort: moved.contains(move.segment),
                plannedWatts: planned.indices.contains(shown) ? RiddenSegments.targetWatts(planned[shown]) : nil,
                targetWatts: target.indices.contains(shown) ? RiddenSegments.targetWatts(target[shown]) : nil
            ))
        }
        return steps
    }

    /// Per segment moved by hand while it ran: its target averaged over its ridden seconds, so a tap
    /// just before the end doesn't judge the whole interval by the new target.
    private static func meanTargets(
        _ ridden: [RideSegment], results: [InterchangeCyclingSession.SegmentResult], shifts: [RideMetrics.EffortShift]
    ) -> [Int: Int] {
        var means: [Int: Int] = [:]
        var start = 0
        for segment in results {
            defer { start += segment.actualSeconds }
            let own = shifts.filter { $0.segment == segment.index }
            guard !own.isEmpty, segment.actualSeconds > 0, ridden.indices.contains(segment.index),
                  let last = RiddenSegments.targetWatts(ridden[segment.index]) else { continue }
            let missing = own.reduce(0.0) { sum, shift in
                let before = min(max(shift.second - start, 0), segment.actualSeconds)
                return sum + shift.watts * Double(before)
            }
            means[segment.index] = Int((Double(last) - missing / Double(segment.actualSeconds)).rounded())
        }
        return means
    }

    // MARK: - Series

    /// The series number of each work interval in `work` (indices in order).
    static func seriesNumbers(_ work: [Int], written: [RideSegment]) -> [Int] {
        var numbers: [Int] = []
        var number = 0
        var recovery: [Shape]?
        for (position, index) in work.enumerated() {
            guard position > 0 else {
                number = 1
                numbers.append(number)
                continue
            }
            let previous = work[position - 1]
            let gap = (previous + 1..<index).map { Shape(written[$0]) }
            let sameInterval = Shape(written[index]) == Shape(written[previous])
            if sameInterval, recovery == nil || recovery == gap {
                recovery = gap
            } else {
                number += 1
                recovery = nil
            }
            numbers.append(number)
        }
        return numbers
    }

    /// A segment's length and target as written: what makes two intervals or recoveries alike.
    nonisolated struct Shape: Equatable {
        var seconds: Int
        var power: TargetCorridor.Range?
        var ergWatts: Int?

        init(_ segment: RideSegment) {
            seconds = segment.seconds
            power = segment.power
            ergWatts = segment.ergWatts
        }
    }

    private static func series(
        _ intervals: [Interval], work: [Int], results: [Int: InterchangeCyclingSession.SegmentResult]
    ) -> [Series] {
        let groups = Dictionary(grouping: intervals, by: \.series)
        return groups.keys.sorted().compactMap { number -> Series? in
            guard let members = groups[number], let first = members.first, let last = members.last else { return nil }
            let done = members.filter(\.isDone)
            let targets = members.compactMap(\.targetWatts)
            let powers = done.compactMap(\.avgPower)
            let rests = (first.index..<last.index).filter { !work.contains($0) }.compactMap { results[$0] }
            var modes: [InterchangeCyclingSession.ModeUsed] = []
            for mode in members.compactMap(\.modeUsed) where !modes.contains(mode) { modes.append(mode) }
            return Series(
                number: number, plannedSeconds: first.plannedSeconds, planned: members.count, done: done.count,
                targetWatts: targets.min().flatMap { low in targets.max().map { low...$0 } },
                avgPower: weighted(done.map { ($0.seconds, $0.avgPower) }),
                minPower: powers.min(), maxPower: powers.max(),
                firstHeartRate: done.first(where: { $0.avgHeartRate != nil })?.avgHeartRate,
                lastHeartRate: done.last(where: { $0.avgHeartRate != nil })?.avgHeartRate,
                avgCadence: weighted(done.map { ($0.seconds, $0.avgCadence) }),
                inTarget: weighted(done.map { ($0.seconds, $0.inTarget) }),
                modes: modes,
                restPower: weighted(rests.map { ($0.actualSeconds, $0.avgPower) }),
                restHeartRate: weighted(rests.map { ($0.actualSeconds, $0.avgHeartRate) })
            )
        }
    }

    /// The seconds-weighted mean of the values that are there; nil when none is.
    static func weighted(_ values: [(Int, Double?)]) -> Double? {
        var seconds = 0
        var sum = 0.0
        for (length, entry) in values where length > 0 {
            guard let value = entry else { continue }
            seconds += length
            sum += value * Double(length)
        }
        return seconds > 0 ? sum / Double(seconds) : nil
    }
}
