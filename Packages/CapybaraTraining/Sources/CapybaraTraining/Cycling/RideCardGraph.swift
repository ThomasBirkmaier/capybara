import Foundation

/// The graphs on the ride screen's metric cards (issue #932): power and heart rate as columns over
/// the whole ride with the plan behind them, cadence as the spread of the running segment. Pure,
/// so the views only draw.
///
/// Calm by construction: columns are anchored to the ride clock, so a finished column never
/// changes; the width is the planned duration (a free ride's grows in 15-minute steps); the
/// scales only take values that can't fall during the ride. That replaces the five-minute line
/// whose points all shifted every second (#466, #836).
nonisolated public enum RideCardGraph {

    // MARK: - Width and columns

    /// A free ride's graph is at least this wide (seconds).
    public static let freeRideMinimumSpan = 30 * 60
    /// …and grows in steps of this many seconds once the ride passes it.
    public static let freeRideSpanStep = 15 * 60

    /// A planned ride's width: every planned segment, skips ignored so a skip moves nothing, or
    /// the elapsed time if that is longer. At least one second.
    public static func plannedSpan(plannedSeconds: Int, elapsed: Int) -> Int {
        max(plannedSeconds, elapsed, 1)
    }

    /// A free ride's width: 30 minutes, then the elapsed time rounded up to the next 15 minutes.
    public static func freeRideSpan(elapsed: Int) -> Int {
        guard elapsed > freeRideMinimumSpan else { return freeRideMinimumSpan }
        return (elapsed + freeRideSpanStep - 1) / freeRideSpanStep * freeRideSpanStep
    }

    /// Seconds per column: 30 up to an hour, 60 up to two, 120 up to four, 300 beyond — at most
    /// 120 columns for every ride up to the recording's six hours.
    public static func columnSeconds(span: Int) -> Int {
        switch span {
        case ...3600: return 30
        case ...7200: return 60
        case ...14_400: return 120
        default: return 300
        }
    }

    /// The columns from the ride's first second up to `elapsed`: column k covers ridden seconds
    /// k·`columnSeconds` up to the next column, and holds the mean of its recorded seconds, nil
    /// without any. The last column is the running one and may be partial; every column before
    /// it is finished and never changes again.
    public static func columns(_ values: [Int?], elapsed: Int, columnSeconds: Int) -> [Double?] {
        guard columnSeconds > 0, elapsed > 0 else { return [] }
        let end = min(elapsed, values.count)
        let count = (elapsed + columnSeconds - 1) / columnSeconds
        return (0..<count).map { column in
            let lower = column * columnSeconds
            let upper = min(lower + columnSeconds, end)
            guard lower < upper else { return nil }
            var sum = 0
            var recorded = 0
            for value in values[lower..<upper] {
                guard let value else { continue }
                sum += value
                recorded += 1
            }
            return recorded == 0 ? nil : Double(sum) / Double(recorded)
        }
    }

    // MARK: - Plan steps

    /// A stretch of ridden time with one set of targets: a segment, or part of one when a form
    /// change or a brake step came in it, or a period of a free ride's trainer setting.
    nonisolated public struct Step: Equatable, Sendable {
        /// Ridden seconds, `start` inclusive, `end` exclusive.
        public let start: Int
        public let end: Int
        /// The power band the card shows (`displayed(for: .power)`); nil without a target.
        public let power: TargetCorridor.Range?
        public let heartRate: TargetCorridor.Range?

        public init(start: Int, end: Int, power: TargetCorridor.Range?, heartRate: TargetCorridor.Range?) {
            self.start = start
            self.end = end
            self.power = power
            self.heartRate = heartRate
        }

        public func target(_ metric: TargetCorridor.Metric) -> TargetCorridor.Range? {
            switch metric {
            case .power: return power
            case .heartRate: return heartRate
            case .cadence: return nil
            }
        }
    }

    /// A planned ride's steps: each segment over the time it was ridden (a skipped one ends at its
    /// skip) or will be ridden (from the running segment on, by plan). Segments of 0 seconds are
    /// left out. `segments(changes)` resolves the plan with the given form changes and brake
    /// steps (`RiddenSegments.resolve`); each change counts only from its own ridden second, so the
    /// targets of what was ridden before it stay as they were.
    public static func planSteps(
        planned: [Int], skips: [TimeInterval], elapsed: TimeInterval,
        changes: [RideFormChange], segments: ([RideFormChange]) -> [RideSegment]
    ) -> [Step] {
        let position = RideTimeline.position(planned: planned, skips: skips, at: elapsed)
        var spans: [SegmentSpan] = position.laps.map {
            SegmentSpan(index: $0.index, start: Int($0.start.rounded()), end: Int($0.end.rounded()))
        }
        var start = position.segmentStart
        for index in position.index..<planned.count {
            let end = start + TimeInterval(max(planned[index], 0))
            spans.append(SegmentSpan(index: index, start: Int(start.rounded()), end: Int(end.rounded())))
            start = end
        }
        // Regimes: from each change's second on, every change up to it applies.
        let breaks = Array(Set(changes.map(\.second))).sorted()
        var resolved: [Int: [RideSegment]] = [:]
        func segmentsAt(_ second: Int) -> [RideSegment] {
            let regime = breaks.last { $0 <= second } ?? Int.min
            if let cached = resolved[regime] { return cached }
            let result = segments(changes.filter { $0.second <= regime })
            resolved[regime] = result
            return result
        }
        var steps: [Step] = []
        for span in spans where span.end > span.start {
            let cuts = [span.start] + breaks.filter { $0 > span.start && $0 < span.end } + [span.end]
            for (from, to) in zip(cuts, cuts.dropFirst()) {
                let plan = segmentsAt(from)
                let segment = plan.indices.contains(span.index) ? plan[span.index] : nil
                let step = Step(
                    start: from, end: to,
                    power: segment?.power?.displayed(for: .power), heartRate: segment?.heartRate
                )
                // A change that left this segment's targets alone doesn't split its step.
                if let last = steps.last, last.end == step.start, last.power == step.power,
                   last.heartRate == step.heartRate, from != span.start {
                    steps[steps.count - 1] = Step(
                        start: last.start, end: step.end, power: last.power, heartRate: last.heartRate
                    )
                } else {
                    steps.append(step)
                }
            }
        }
        return steps
    }

    /// One segment's ridden or planned time.
    private struct SegmentSpan {
        let index: Int
        let start: Int
        let end: Int
    }

    /// A free ride's steps up to `elapsed`: one per trainer setting, ERG with a band of ±5 % of
    /// its watts (at least ±5 W, as the card shows it), Free without a target.
    public static func freeRideSteps(_ settings: FreeRide.Settings, elapsed: Int) -> [Step] {
        let periods = [(0, settings.start)] + settings.changes.map { (Int($0.elapsed.rounded()), $0.setting) }
        var steps: [Step] = []
        for (offset, period) in periods.enumerated() {
            let start = max(0, period.0)
            let end = offset + 1 < periods.count ? min(periods[offset + 1].0, elapsed) : elapsed
            guard end > start else { continue }
            let power = period.1.mode == .erg
                ? TargetCorridor.Range(Double(period.1.ergWatts), Double(period.1.ergWatts)).displayed(for: .power)
                : nil
            steps.append(Step(start: start, end: end, power: power, heartRate: nil))
        }
        return steps
    }

    /// Whether finished column `index` is dimmed: only when it lies wholly inside one step with a
    /// target for `metric` and its mean is outside that target. A column across a step boundary,
    /// or under no target, is never dimmed.
    public static func isDimmed(
        column index: Int, mean: Double, columnSeconds: Int, steps: [Step], metric: TargetCorridor.Metric
    ) -> Bool {
        let start = index * columnSeconds
        let end = start + columnSeconds
        guard let step = steps.first(where: { $0.start <= start && $0.end >= end }),
              let target = step.target(metric) else { return false }
        return !target.contains(mean)
    }

    // MARK: - Scales

    /// The power scale: 0 W up to the highest of the written plan's targets (before any change
    /// during the ride, so a cut can't shrink it), the steps' targets, the finished columns and
    /// 100 W, times 1.1, rounded up to the next 50 W.
    public static func powerScale(
        writtenPlan: [RideSegment], steps: [Step], finishedColumns: [Double?]
    ) -> ClosedRange<Double> {
        let highest = (writtenPlan.compactMap { $0.power?.displayed(for: .power).upper }
            + steps.compactMap { $0.power?.upper }
            + finishedColumns.compactMap { $0 }
            + [100]).max() ?? 100
        return 0...(ceil(highest * 1.1 / 50) * 50)
    }

    /// The heart-rate scale: the fixed zone scale (#836) widened by every planned heart-rate
    /// target of the ride, so it stays the same in every segment; without at least three zones,
    /// 60 bpm up to the higher of 180 bpm and the highest column + 10, rounded up to 10, widened
    /// by the planned targets the same way.
    public static func heartRateScale(
        zones: [TrainingZones.Zone], targets: [TargetCorridor.Range], columns: [Double?]
    ) -> ClosedRange<Double> {
        let union = targets.isEmpty ? nil : TargetCorridor.Range(
            targets.map(\.lower).min() ?? 0, targets.map(\.upper).max() ?? 0
        )
        if let scale = TrainingZones.heartRateScale(zones: zones, target: union) { return scale }
        let highest = max(180, (columns.compactMap { $0 }.max() ?? 0) + 10, union?.upper ?? 0)
        let lowest = min(60, union?.lower ?? 60)
        return lowest...(ceil(highest / 10) * 10)
    }

    /// The vertical position of `value` in `scale`, 0 = bottom, 1 = top, clamped.
    public static func fraction(of value: Double, in scale: ClosedRange<Double>) -> Double {
        let span = scale.upperBound - scale.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (value - scale.lowerBound) / span))
    }

    // MARK: - Next segment

    /// What comes next on a planned ride: the seconds until the next segment with a length, and
    /// its power band as the card will show it. nil in the last segment, before a segment
    /// without a power target, and once the plan is done.
    nonisolated public struct NextSegment: Equatable, Sendable {
        public let seconds: Int
        /// The band the card will show (`displayed(for: .power)`).
        public let power: TargetCorridor.Range
        /// The target as planned, for the hint's wording ("250 W" rather than its ±5 % band).
        public let planned: TargetCorridor.Range

        public init(seconds: Int, power: TargetCorridor.Range, planned: TargetCorridor.Range) {
            self.seconds = seconds
            self.power = power
            self.planned = planned
        }
    }

    public static func nextSegment(_ segments: [RideSegment], position: RideTimeline.Position) -> NextSegment? {
        guard !position.isFinished,
              let next = segments.indices.first(where: { $0 > position.index && segments[$0].seconds > 0 }),
              let planned = segments[next].power else { return nil }
        return NextSegment(
            seconds: Int(position.remaining.rounded(.up)), power: planned.displayed(for: .power), planned: planned
        )
    }

    // MARK: - Cadence spread

    /// A free ride's cadence spread covers its last ten minutes.
    public static let freeRideSpreadSeconds = 600

    /// How often each whole rpm was ridden: `counts[i]` for `lower + i` rpm, edges collecting
    /// what lies beyond; `share` the whole percent of counted seconds inside the target.
    nonisolated public struct CadenceSpread: Equatable, Sendable {
        public let lower: Int
        public let counts: [Int]
        public let share: Int?

        public var upper: Int { lower + counts.count - 1 }
        /// The highest count, at least 1, for the column heights.
        public var peak: Int { max(1, counts.max() ?? 0) }
    }

    /// The window a free ride's spread counts: the last 600 ridden seconds.
    public static func freeRideSpreadWindow(elapsed: Int) -> Range<Int> {
        max(0, elapsed - freeRideSpreadSeconds)..<max(0, elapsed)
    }

    /// The spread of the recorded cadences above 0 rpm in `window` (ridden seconds). With a target
    /// the range runs 10 rpm either side of it; without one, 15 rpm either side of 90 until 60
    /// seconds from `anchor` on are counted (the segment's start; a free ride's start), then of
    /// the median of those first 60, rounded to 5 rpm — fixed from then on, so the columns don't
    /// wander even while a free ride's window slides.
    public static func cadenceSpread(
        _ values: [Int?], window: Range<Int>, anchor: Int, target: TargetCorridor.Range?
    ) -> CadenceSpread {
        let lowerIndex = min(max(0, window.lowerBound), values.count)
        let upperIndex = min(max(lowerIndex, window.upperBound), values.count)
        let counted = values[lowerIndex..<upperIndex].compactMap { $0 }.filter { $0 > 0 }
        let lower: Int
        let upper: Int
        if let target {
            lower = Int(target.lower.rounded(.down)) - 10
            upper = Int(target.upper.rounded(.up)) + 10
        } else {
            let since = values[min(max(0, anchor), upperIndex)..<upperIndex]
            let opening = since.lazy.compactMap { $0 }.filter { $0 > 0 }.prefix(60)
            let centre = opening.count < 60 ? 90 : Int((median(Array(opening)[...]) / 5).rounded()) * 5
            lower = centre - 15
            upper = centre + 15
        }
        let floor = max(0, lower)
        var counts = Array(repeating: 0, count: max(1, upper - floor + 1))
        for cadence in counted {
            counts[min(max(cadence, floor), floor + counts.count - 1) - floor] += 1
        }
        var share: Int?
        if let target, !counted.isEmpty {
            let inside = counted.filter { target.contains(Double($0)) }.count
            share = Int((Double(inside) * 100 / Double(counted.count)).rounded())
        }
        return CadenceSpread(lower: floor, counts: counts, share: share)
    }

    private static func median(_ values: ArraySlice<Int>) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? Double(sorted[middle - 1] + sorted[middle]) / 2
            : Double(sorted[middle])
    }
}
