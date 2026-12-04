import Foundation

/// The history of one unit (issue #474): every ride of the same unit as a point per figure,
/// the change since the first ride with its verdict, the one sentence at the top, and two rides
/// laid onto one time axis. The figures are those of `RideAnalysis` (#473).
///
/// Issue #748: watts per beat of the same workout scatter by about 2.4 % per ride even at the same
/// power (the change from one ride to the next by 3.4 %; the heart rate moves by ±4–5 bpm from day
/// to day), so "fitter" or "less fit" is called only beyond that: from four rides with an
/// efficiency on, the mean of the first two against the mean of the last two must differ by
/// `efficiencyThresholdAveraged` (4 %); with two or three, the first against the last by
/// `efficiencyThresholdSingle` (6 %) (`efficiencyChange`). At constant form that is about one
/// false verdict in ten.
nonisolated public enum RideTrend {

    /// From this many rides with an efficiency on, the first two and the last two are averaged.
    static let efficiencyAveragedRides = 4
    /// The relative change of efficiency the averaged rides must reach to count as fitter (or,
    /// negative, less fit); below it the unit counts as "about the same".
    static let efficiencyThresholdAveraged = 0.04
    /// The same for two or three rides, first against last: one ride's noise is not averaged out.
    static let efficiencyThresholdSingle = 0.06

    // MARK: - Points

    /// One ride in the history: a ridden day, or an imported ride (issue #627) whose id is in `dayID`.
    nonisolated public struct Point: Equatable, Sendable {
        public var dayID: UUID
        public var date: Date
        /// The day's form in percent (−10 … +10), 0 = none.
        public var formPercent: Int
        /// FTP the ride started with, if known.
        public var thresholdWatts: Int?
        public var summary: RideAnalysis.Summary
        public var rpe: Double?
        /// An imported ride's description (issue #627), e.g. the intensity it was ridden at
        /// ("@95%"); empty for a Capybara ride.
        public var note: String

        public init(
            dayID: UUID, date: Date, formPercent: Int, thresholdWatts: Int?, summary: RideAnalysis.Summary,
            rpe: Double?, note: String = ""
        ) {
            self.dayID = dayID
            self.date = date
            self.formPercent = formPercent
            self.thresholdWatts = thresholdWatts
            self.summary = summary
            self.rpe = rpe
            self.note = note
        }

        /// The figures the efficiency verdict reads (issue #856).
        public var figures: Figures {
            Figures(
                efficiency: summary.efficiency, workPower: summary.workPower, workHeartRate: summary.workHeartRate,
                decouplingPercent: summary.decouplingPercent
            )
        }
    }

    /// Issue #856: the figures the efficiency verdict reads, as plain values: what a `Point` holds
    /// in its summary, or what the export carries per ride (`cycling.result.work`,
    /// `decouplingPercent`), so the MCP server judges by the same rule without a summary.
    nonisolated public struct Figures: Equatable, Sendable {
        /// Watts per beat over the work seconds.
        public var efficiency: Double?
        public var workPower: Double?
        public var workHeartRate: Double?
        public var decouplingPercent: Double?

        public init(
            efficiency: Double?, workPower: Double? = nil, workHeartRate: Double? = nil,
            decouplingPercent: Double? = nil
        ) {
            self.efficiency = efficiency
            self.workPower = workPower
            self.workHeartRate = workHeartRate
            self.decouplingPercent = decouplingPercent
        }
    }

    /// The figures of the history; the first five are the charts, the rest the tiles.
    nonisolated public enum Metric: String, CaseIterable, Sendable {
        case efficiency, power, heartRate, cadence, decoupling
        case recovery, inTarget, heartRateDrift, rpe

        public static let charts: [Metric] = [.efficiency, .power, .heartRate, .cadence, .decoupling]
        public static let tiles: [Metric] = [.recovery, .inTarget, .heartRateDrift, .rpe]

        /// Whether more is better; nil for cadence, which is no better or worse.
        public var higherIsBetter: Bool? {
            switch self {
            case .efficiency, .power, .recovery, .inTarget: return true
            case .heartRate, .decoupling, .heartRateDrift, .rpe: return false
            case .cadence: return nil
            }
        }

        public func value(_ point: Point) -> Double? {
            let summary = point.summary
            switch self {
            case .efficiency: return summary.efficiency
            case .power: return summary.workPower
            case .heartRate: return summary.workHeartRate
            case .cadence: return summary.workCadence
            case .decoupling: return summary.decouplingPercent
            case .recovery: return summary.heartRateRecovery
            case .inTarget: return summary.inTarget.map { $0 * 100 }
            case .heartRateDrift: return RideTrend.heartRateDrift(summary)
            case .rpe: return point.rpe
            }
        }
    }

    /// The heart rate in the last interval against the first, in bpm ("interval 3 vs 1").
    public static func heartRateDrift(_ summary: RideAnalysis.Summary) -> Double? {
        guard summary.intervals.count >= 2, let first = summary.intervals.first?.avgHeartRate,
              let last = summary.intervals.last?.avgHeartRate else { return nil }
        return last - first
    }

    // MARK: - Change

    nonisolated public enum Verdict: Equatable, Sendable {
        case better, worse, same, unrated
    }

    nonisolated public struct Change: Equatable, Sendable {
        public var first: Double
        public var last: Double
        public var verdict: Verdict
        public var delta: Double { last - first }
    }

    /// The change from the first to the last ride that has the figure; nil with fewer than two.
    public static func change(_ points: [Point], _ metric: Metric) -> Change? {
        let values = points.compactMap { metric.value($0) }
        guard values.count >= 2, let first = values.first, let last = values.last else { return nil }
        return Change(first: first, last: last, verdict: verdict(first: first, last: last, metric.higherIsBetter))
    }

    /// Issue #748: the efficiency's change and verdict beyond the ride-to-ride noise. Among the
    /// rides with an efficiency: with `efficiencyAveragedRides` or more, the mean of the first two
    /// against the mean of the last two (`first`, `last`), better or worse from a relative change
    /// of `efficiencyThresholdAveraged`; with two or three, the first against the last, from
    /// `efficiencyThresholdSingle`; else the same. nil with fewer than two.
    public static func efficiencyChange(_ points: [Point]) -> Change? {
        efficiencyChange(of: points.map(\.figures))
    }

    /// `efficiencyChange(_:)` over plain figures (issue #856), for rides read from the export.
    public static func efficiencyChange(of rides: [Figures]) -> Change? {
        guard let groups = efficiencyGroups(rides),
              let first = mean(groups.first, \.efficiency), let last = mean(groups.last, \.efficiency)
        else { return nil }
        let threshold = groups.first.count > 1 ? efficiencyThresholdAveraged : efficiencyThresholdSingle
        let verdict: Verdict
        if first > 0, (last - first) / first >= threshold {
            verdict = .better
        } else if first > 0, (last - first) / first <= -threshold {
            verdict = .worse
        } else {
            verdict = .same
        }
        return Change(first: first, last: last, verdict: verdict)
    }

    /// The relative change `efficiencyChange` needs for a verdict among `rides`: 4 % when it
    /// averages the first and the last two, else 6 %; nil with fewer than two rated rides.
    public static func efficiencyThreshold(of rides: [Figures]) -> Double? {
        efficiencyGroups(rides).map { $0.first.count > 1 ? efficiencyThresholdAveraged : efficiencyThresholdSingle }
    }

    /// The rides `efficiencyChange` compares: the first and the last two of those with an
    /// efficiency (one each with fewer than `efficiencyAveragedRides`); nil with fewer than two.
    static func efficiencyGroups(_ rides: [Figures]) -> (first: [Figures], last: [Figures])? {
        let rated = rides.filter { $0.efficiency != nil }
        guard rated.count >= 2 else { return nil }
        let size = rated.count >= efficiencyAveragedRides ? 2 : 1
        return (Array(rated.prefix(size)), Array(rated.suffix(size)))
    }

    /// The mean of `value` over those of `rides` that have it; nil when none has.
    static func mean(_ rides: [Figures], _ value: (Figures) -> Double?) -> Double? {
        let values = rides.compactMap(value)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    static func verdict(first: Double, last: Double, _ higherIsBetter: Bool?) -> Verdict {
        guard let higherIsBetter else { return .unrated }
        if abs(last - first) < 0.0001 { return .same }
        return (last > first) == higherIsBetter ? .better : .worse
    }

    // MARK: - Headline

    nonisolated public enum Headline: Equatable, Sendable {
        /// More watts per beat than at the first ride.
        case fitter(powerDelta: Int, heartRateDelta: Int, decouplingHalved: Bool)
        case lessFit(powerDelta: Int, heartRateDelta: Int)
        case same
        /// One ride only, or none with heart rate.
        case tooFew
    }

    /// The sentence from `efficiencyChange` (issue #748). The power and heart-rate changes it
    /// names are taken between the same rides: the means of the last two against the first two
    /// when averaged, else the last against the first (0 when those rides lack the figure).
    public static func headline(_ points: [Point]) -> Headline {
        headline(of: points.map(\.figures))
    }

    /// `headline(_:)` over plain figures (issue #856), for rides read from the export.
    public static func headline(of rides: [Figures]) -> Headline {
        guard let groups = efficiencyGroups(rides), let efficiency = efficiencyChange(of: rides), efficiency.first > 0
        else { return .tooFew }
        func delta(_ value: (Figures) -> Double?) -> Int {
            guard let first = mean(groups.first, value), let last = mean(groups.last, value) else { return 0 }
            return Int((last - first).rounded())
        }
        switch efficiency.verdict {
        case .better:
            let decoupling = rides.compactMap(\.decouplingPercent)
            var halved = false
            if decoupling.count >= 2, let first = decoupling.first, let last = decoupling.last {
                halved = first > 0 && last <= first / 2
            }
            return .fitter(
                powerDelta: delta(\.workPower), heartRateDelta: delta(\.workHeartRate), decouplingHalved: halved
            )
        case .worse:
            return .lessFit(powerDelta: delta(\.workPower), heartRateDelta: delta(\.workHeartRate))
        case .same, .unrated:
            return .same
        }
    }

    // MARK: - Selection

    /// Ticking a ride in "All rides": two at most, a third replaces the one ticked first.
    public static func toggle(_ id: UUID, in selection: [UUID]) -> [UUID] {
        if selection.contains(id) { return selection.filter { $0 != id } }
        return Array((selection + [id]).suffix(2))
    }

    // MARK: - Two rides on one axis

    /// `series` (1 Hz) of a ride laid onto `axis`: each of the ride's segments is stretched or
    /// squeezed onto the axis' segment of the same index, so a longer pause or a skipped segment
    /// doesn't shift the rest. Returns one value per axis second; nil where the ride has none.
    public static func aligned(_ series: [Int?], spans: [RideMetrics.Span], onto axis: [RideMetrics.Span]) -> [Int?] {
        let byIndex = Dictionary(spans.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        let length = Int(axis.map(\.end).max() ?? 0)
        var result = [Int?](repeating: nil, count: max(0, length))
        for target in axis {
            guard let source = byIndex[target.index], source.end > source.start, target.end > target.start else {
                continue
            }
            let scale = (source.end - source.start) / (target.end - target.start)
            for second in Int(target.start)..<min(Int(target.end), length) {
                let position = Int(source.start + (Double(second) - target.start) * scale)
                result[second] = series.indices.contains(position) ? series[position] : nil
            }
        }
        return result
    }

    /// The comparison of two rides: the averages in the intervals and their changes.
    nonisolated public struct Pair: Equatable, Sendable {
        public var power: RideAnalysis.Delta?
        public var heartRate: RideAnalysis.Delta?
        public var cadence: RideAnalysis.Delta?
    }

    public static func pair(newer: RideAnalysis.Summary, older: RideAnalysis.Summary) -> Pair {
        Pair(
            power: RideAnalysis.Delta(newer.workPower, older.workPower),
            heartRate: RideAnalysis.Delta(newer.workHeartRate, older.workHeartRate),
            cadence: RideAnalysis.Delta(newer.workCadence, older.workCadence)
        )
    }
}

extension RideTrend {
    /// The history points of `days` (the rides of one unit, oldest first). `wholeRide` measures
    /// them over the whole ride, to stand beside imported rides (issue #627).
    @MainActor
    public static func points(_ days: [TrainingDay], profile: PowerProfile?, wholeRide: Bool = false) -> [Point] {
        days.compactMap { day in
            guard let summary = RideAnalysis.summarize(day, profile: profile, wholeRide: wholeRide) else { return nil }
            return Point(
                dayID: day.id, date: RideHistory.riddenAt(day),
                formPercent: day.rideScaling?.scaling.overallPercent ?? 0,
                thresholdWatts: day.rideScaling?.profile?.thresholdWatts,
                summary: summary, rpe: day.rideResult?.rpe
            )
        }
    }
}
