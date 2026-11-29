import Foundation

/// "Is it working?" (issue #520): rising, stagnating or falling, per main lift and for the bike,
/// over the last weeks — the traffic light at the top of the Progress tab.
///
/// The strength light reads the running 1RM estimate (`OneRepMaxEstimate`, issue #745), never
/// single days: a day's form varies by 4–5 %, more than the threshold, so a line through the days'
/// values flipped on noise. It compares the estimate now with the estimate six weeks ago (the last
/// state on or before the window's start; for a lift younger than the window, the first state in
/// it), and calls a change rising or falling only when it is at least `changeThreshold`, at least
/// the estimate's own deviation and (issue #750) at least what the reference is less certain than
/// the estimate now: a young lift's reference is one unsmoothed day's reading, which scatters by
/// about that much. Deload weeks count like any other: the estimate weighs every rated set. The
/// days' estimated 1RMs outside deload weeks (`liftSamples`, reliable sets only per
/// `OneRepMax.isReliableEstimate`, #503) remain what the focus card's "recent" reads. A deload week
/// is recognised exactly as the Claude export's weekly series does it
/// (`InterchangeWeeklySeries.markDeloads`: the week's own deload mark (#516), and for unmarked older
/// weeks the name "Deload" or planned hard sets under 60 % of the block's median week), so the app
/// and Claude agree.
///
/// The bike trend runs on efficiency (watts per heartbeat, `RideAnalysis`) of one unit's rides,
/// the same figure the ride history reads as "fitter" or "less fit" (`RideTrend`): more power at
/// the same pulse. Its direction is the least-squares slope through the window's values, as a
/// share of their mean, projected over the whole window (six weeks). One good or bad day therefore
/// can't flip it on its own. Issue #748: the same workout's watts per beat scatter by about 2.4 %
/// per ride, so the bike needs `rideMinimumSamples` rides in the window, and rising or falling
/// needs the fitted change to reach `changeThreshold` and `rideStandardErrors` (1.65) times its
/// standard error from a per-ride noise of `rideEfficiencyNoise` (`rideTrend`): about one false
/// verdict in ten at constant form.
public enum ProgressTrend {

    /// The window looked at: six weeks.
    nonisolated public static let windowDays = 42
    /// Fewer values (for a lift: measured days) in the window than this give no verdict.
    nonisolated public static let minimumSamples = 3
    /// The values must also span at least two weeks.
    nonisolated public static let minimumSpanDays = 14
    /// A change of at least this share over the window counts as rising (or, negative, as
    /// falling); anything smaller as stagnating. 2 % in six weeks is about one plate step on a
    /// 120 kg squat. For a lift the change must also reach the estimate's own deviation.
    nonisolated public static let changeThreshold = 0.02
    /// Issue #748: the bike's light needs this many efficiency values in the window …
    nonisolated public static let rideMinimumSamples = 4
    /// … and a fitted change of at least `rideStandardErrors` standard errors from this relative
    /// noise per ride …
    nonisolated public static let rideEfficiencyNoise = 0.025
    /// … with this many standard errors: about one false verdict in ten at constant form.
    nonisolated public static let rideStandardErrors = 1.65

    nonisolated public enum Direction: Equatable, Sendable {
        case rising, stagnating, falling
        /// Not enough values in the window to say.
        case tooFew
    }

    /// One dated value.
    nonisolated public struct Sample: Equatable, Sendable {
        public var date: Date
        public var value: Double

        public init(date: Date, value: Double) {
            self.date = date
            self.value = value
        }
    }

    nonisolated public struct Trend: Equatable, Sendable {
        public var direction: Direction
        /// The change over the whole window (+0.03 = +3 % in six weeks): for the bike the fitted
        /// change as a share of the mean, for a lift the estimate now against six weeks ago; nil
        /// with too few values.
        public var relativeChange: Double?
        /// The newest value in the window, else the newest value at all; for a lift the running
        /// estimate as of now, dated to its last measured day. nil without any.
        public var latest: Sample?
        /// How many values the verdict rests on (for a lift: measured days in the window).
        public var sampleCount: Int
    }

    /// The trend of `samples` (any order) as of `now`, for a figure where more is better.
    /// - Parameters:
    ///   - minimumSamples: fewer values in the window give `.tooFew`.
    ///   - noise: issue #748: the relative noise of one value; with it, rising or falling also
    ///     needs the fitted change to reach `standardErrors` times its standard error
    ///     (`fittedStandardError`). nil judges by `changeThreshold` alone.
    ///   - standardErrors: how many standard errors `noise` asks for.
    nonisolated public static func trend(
        _ samples: [Sample], now: Date, windowDays: Int = Self.windowDays,
        minimumSamples: Int = Self.minimumSamples, noise: Double? = nil, standardErrors: Double = 1
    ) -> Trend {
        let sorted = samples.sorted { $0.date < $1.date }
        let windowStart = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let window = sorted.filter { $0.date >= windowStart && $0.date <= now }
        let latest = window.last ?? sorted.last { $0.date <= now }
        guard window.count >= minimumSamples,
              let first = window.first, let last = window.last,
              last.date.timeIntervalSince(first.date) >= Double(minimumSpanDays) * 86_400,
              let relative = fittedRelativeChange(window, windowDays: windowDays)
        else {
            return Trend(direction: .tooFew, relativeChange: nil, latest: latest, sampleCount: window.count)
        }
        let standardError = noise.flatMap { fittedStandardError(window, windowDays: windowDays, noise: $0) } ?? 0
        let needed = standardErrors * standardError
        let direction: Direction
        if relative >= changeThreshold && relative >= needed {
            direction = .rising
        } else if relative <= -changeThreshold && -relative >= needed {
            direction = .falling
        } else {
            direction = .stagnating
        }
        return Trend(direction: direction, relativeChange: relative, latest: latest, sampleCount: window.count)
    }

    /// The samples' day offsets from the first one, as the fitted line reads them.
    nonisolated private static func offsets(of samples: [Sample]) -> [Double] {
        guard let origin = samples.first?.date else { return [] }
        return samples.map { $0.date.timeIntervalSince(origin) / 86_400 }
    }

    /// Σ (day offset − mean day offset)²; 0 without samples.
    nonisolated private static func spreadOfDays(_ dayOffsets: [Double]) -> Double {
        guard !dayOffsets.isEmpty else { return 0 }
        let meanX = dayOffsets.reduce(0, +) / Double(dayOffsets.count)
        return dayOffsets.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
    }

    /// Least-squares slope (per day) × `windowDays` ÷ mean: the change the fitted line implies over
    /// the whole window, however the samples are spread in it. nil when the mean is not positive
    /// or all dates match.
    nonisolated static func fittedRelativeChange(_ samples: [Sample], windowDays: Int) -> Double? {
        guard !samples.isEmpty else { return nil }
        let dayOffsets = offsets(of: samples)
        let values = samples.map(\.value)
        let count = Double(samples.count)
        let meanX = dayOffsets.reduce(0, +) / count
        let meanY = values.reduce(0, +) / count
        let variance = spreadOfDays(dayOffsets)
        guard meanY > 0, variance > 0 else { return nil }
        let covariance = zip(dayOffsets, values).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
        return covariance / variance * Double(windowDays) / meanY
    }

    /// Issue #748: the standard error of `fittedRelativeChange` when each value scatters by the
    /// relative `noise`: `noise × windowDays ÷ √Σ (day offset − mean day offset)²`. nil when all
    /// dates match.
    nonisolated static func fittedStandardError(_ samples: [Sample], windowDays: Int, noise: Double) -> Double? {
        let spread = spreadOfDays(offsets(of: samples))
        guard spread > 0 else { return nil }
        return noise * Double(windowDays) / spread.squareRoot()
    }

    // MARK: - Strength

    /// One main lift's light.
    public struct LiftTrend: Equatable, Identifiable {
        /// The `Exercise.id`.
        public var id: UUID
        public var name: String
        public var trend: Trend
    }

    /// The light of each of `lifts` (the profile's main lifts) that has history, in name order,
    /// from the lifts' running 1RM estimates (issue #745).
    public static func liftTrends(
        lifts: [Exercise],
        blocks: [TrainingBlock],
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [LiftTrend] {
        let samples = liftSamples(
            lifts: lifts, blocks: blocks, allMetrics: allMetrics, snapshots: snapshots,
            increment: increment, oneRMIncrement: oneRMIncrement, curves: curves, calendar: calendar
        )
        let states = liftStates(lifts: lifts, curves: curves, calendar: calendar)
        return liftTrends(lifts: lifts, samples: samples, states: states, now: now, calendar: calendar)
    }

    /// The light of each of `lifts` with an entry in `samples` (`liftSamples`: the lift has
    /// history), in name order, from its running estimate in `states` (`liftStates`). A lift with
    /// history but no estimate (no rated set) gets `.tooFew` without a latest value.
    public static func liftTrends(
        lifts: [Exercise], samples: [UUID: [Sample]], states: [UUID: [OneRepMaxEstimate.State]],
        now: Date = Date(), calendar: Calendar = .current
    ) -> [LiftTrend] {
        lifts
            .compactMap { lift -> LiftTrend? in
                guard samples[lift.id] != nil else { return nil }
                let trend = liftTrend(states[lift.id] ?? [], now: now, calendar: calendar)
                return LiftTrend(id: lift.id, name: lift.name, trend: trend)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The running 1RM estimate of each of `lifts` after every measured day
    /// (`OneRepMaxEstimate.states`), read with the athlete's `curves`.
    public static func liftStates(
        lifts: [Exercise], curves: LoadCurves = .standard, calendar: Calendar = .current
    ) -> [UUID: [OneRepMaxEstimate.State]] {
        var result: [UUID: [OneRepMaxEstimate.State]] = [:]
        for lift in lifts where result[lift.id] == nil {
            result[lift.id] = OneRepMaxEstimate.states(for: lift, curves: curves, calendar: calendar)
        }
        return result
    }

    /// A lift's light from its running estimate (`states`, oldest first) as of `now` (issue #745).
    /// - The window holds the measured days with `today − windowDays < day ≤ today`; fewer than
    ///   `minimumSamples` of them, or spanning less than `minimumSpanDays`, give `.tooFew`.
    /// - `current` is the last state on or before today, `reference` the last state on or before
    ///   the window's start, else (a lift younger than the window) the first state in it.
    /// - The change is `current ÷ reference − 1`; rising (falling) when it is at least
    ///   `changeThreshold`, at least `current`'s own relative deviation (not grown by the days
    ///   since) and at least `√max(0, reference deviation² − current deviation²)`, what the
    ///   reference is less certain than the estimate now (issue #750), up (down); else stagnating.
    ///   At a constant strength the estimate's errors are nested, so a reference that is a single
    ///   unsmoothed reading (a lift younger than the window, or one whose state before the window
    ///   is still among its first) scatters against the estimate by about that much. For a settled
    ///   lift the reference is about as sure as the estimate now and the term is near zero.
    nonisolated public static func liftTrend(
        _ states: [OneRepMaxEstimate.State], now: Date, windowDays: Int = Self.windowDays,
        calendar: Calendar = .current
    ) -> Trend {
        let today = calendar.startOfDay(for: now)
        let windowStart = calendar.date(byAdding: .day, value: -windowDays, to: today) ?? today
        let past = states.filter { $0.date <= today }
        let window = past.filter { $0.date > windowStart }
        let latest = past.last.map { Sample(date: $0.date, value: $0.kilograms) }
        let span = window.first.flatMap { first in
            window.last.flatMap { calendar.dateComponents([.day], from: first.date, to: $0.date).day }
        } ?? 0
        guard window.count >= minimumSamples, span >= minimumSpanDays,
              let current = past.last,
              let reference = past.last(where: { $0.date <= windowStart }) ?? window.first,
              reference.kilograms > 0
        else {
            return Trend(direction: .tooFew, relativeChange: nil, latest: latest, sampleCount: window.count)
        }
        let relative = current.kilograms / reference.kilograms - 1
        let referenceSpread = max(
            0, reference.relativeDeviation * reference.relativeDeviation
                - current.relativeDeviation * current.relativeDeviation
        ).squareRoot()
        let needed = max(current.relativeDeviation, referenceSpread)
        let direction: Direction
        if relative >= changeThreshold && relative >= needed {
            direction = .rising
        } else if relative <= -changeThreshold && -relative >= needed {
            direction = .falling
        } else {
            direction = .stagnating
        }
        return Trend(direction: direction, relativeChange: relative, latest: latest, sampleCount: window.count)
    }

    /// The estimated 1RMs of each of `lifts` outside the deload weeks of `blocks` (issue #658:
    /// what the focus card's "recent" reads; the light reads the running estimate instead). Only
    /// lifts with any history have an entry; it may be empty when no set qualified for an estimate.
    /// `curves` are the athlete's `LoadCurves` (issue #734).
    public static func liftSamples(
        lifts: [Exercise],
        blocks: [TrainingBlock],
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        calendar: Calendar = .current
    ) -> [UUID: [Sample]] {
        let deloadDays = deloadDayIDs(in: blocks, exercises: allMetrics, snapshots: snapshots)
        let sources = RecordSources(snapshots: snapshots, curves: curves, calendar: calendar)
        var result: [UUID: [Sample]] = [:]
        for lift in lifts {
            let points = ExerciseHistory.points(
                for: lift, allMetrics: allMetrics, sources: sources,
                increment: increment, oneRMIncrement: oneRMIncrement
            )
            guard !points.isEmpty else { continue }
            result[lift.id] = samples(of: points, excluding: deloadDays)
        }
        return result
    }

    /// The estimated-1RM samples of `points`; a calendar day whose sessions all lie in deload
    /// weeks is left out.
    nonisolated static func samples(of points: [ExerciseHistory.Point], excluding deloadDays: Set<UUID>) -> [Sample] {
        points.compactMap { point in
            guard let value = point.estimatedOneRM,
                  !point.dayIDs.allSatisfy(deloadDays.contains)
            else { return nil }
            return Sample(date: point.date, value: value)
        }
    }

    /// The ids of every day in a deload week of `blocks` — see the type comment for the rule.
    static func deloadDayIDs(
        in blocks: [TrainingBlock], exercises: [Exercise], snapshots: [StrengthSnapshot]
    ) -> Set<UUID> {
        let inputs = InterchangeWeeklySeries.Inputs(exercises: exercises, snapshots: snapshots)
        var ids = Set<UUID>()
        for block in blocks {
            let weeks = InterchangeWeeklySeries.markDeloads(
                InterchangeWeeklySeries.cycleWeeks(of: block), inputs: inputs
            )
            for week in weeks where week.isDeload {
                ids.formUnion(week.days.map(\.id))
            }
        }
        return ids
    }

    // MARK: - Bike

    /// The bike's light: one unit's efficiency trend plus the threshold power then and now.
    public struct RideProgress: Equatable {
        /// The unit the light rests on (`TrainingDay.rideName`).
        public var unitName: String
        /// Efficiency (W per beat) of that unit's rides in the window.
        public var efficiency: Trend
        /// FTP the oldest and the newest ride of the unit in the window started with, when known.
        public var firstThresholdWatts: Int?
        public var lastThresholdWatts: Int?
    }

    /// One ride unit's rides with how often it was ridden in the window and when last.
    private struct UnitCandidate {
        var rides: [TrainingDay]
        var recent: Int
        var last: Date
    }

    /// The bike's light over the ridden days in `days` (any order). Watts per beat depend on the
    /// ride's intensity, so — like the ride history (`RideHistory.rides(sameAs:)`) — only rides of
    /// one unit are compared: the unit ridden most often in the window (ties: the one ridden
    /// last). Free rides belong to no unit. nil without any unit ridden.
    public static func rideProgress(
        days: [TrainingDay], profile: PowerProfile?, now: Date = Date()
    ) -> RideProgress? {
        let rides = days
            .filter { $0.status == .completed && $0.rideResult != nil && RideHistory.riddenAt($0) <= now }
            .sorted { RideHistory.riddenAt($0) < RideHistory.riddenAt($1) }
        let byUnit = Dictionary(grouping: rides) { RideHistory.key(of: $0) ?? "" }.filter { !$0.key.isEmpty }
        let windowStart = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let candidates = byUnit.values.map { unitRides in
            UnitCandidate(
                rides: unitRides,
                recent: unitRides.filter { RideHistory.riddenAt($0) >= windowStart }.count,
                last: unitRides.last.map { RideHistory.riddenAt($0) } ?? .distantPast
            )
        }
        guard let unit = candidates.max(by: { ($0.recent, $0.last) < ($1.recent, $1.last) }),
              let name = unit.rides.last?.rideName
        else { return nil }
        let points = RideTrend.points(unit.rides, profile: profile)
        let samples = points.compactMap { point in
            point.summary.efficiency.map { Sample(date: point.date, value: $0) }
        }
        let thresholds = points.filter { $0.date >= windowStart }.compactMap(\.thresholdWatts)
        return RideProgress(
            unitName: name,
            efficiency: rideTrend(samples, now: now),
            firstThresholdWatts: thresholds.first,
            lastThresholdWatts: thresholds.last
        )
    }

    /// The bike's light on one unit's efficiency values (issue #748): `trend` with at least
    /// `rideMinimumSamples` values and `rideStandardErrors` standard errors from
    /// `rideEfficiencyNoise`.
    nonisolated public static func rideTrend(_ samples: [Sample], now: Date) -> Trend {
        trend(
            samples, now: now, minimumSamples: rideMinimumSamples, noise: rideEfficiencyNoise,
            standardErrors: rideStandardErrors
        )
    }
}
