import Foundation
import SwiftData

/// An athlete's own load–reps curve for one main lift (issue #734): which share of the 1RM goes
/// with a set of so many reps at so much RPE, and how much less the same reps at the same RPE
/// carry later in the day (issue #1091).
///
/// The general chart (`RPETable`) fits the average lifter on a fresh set. Some athletes lose more
/// over a long set than the chart says, others less. The curve bends the chart by one number, the
/// `slope`, and lowers it by the `fatigue` for every set of the same exercise done before that day:
///
///     fraction(reps, RPE, n) = RPETable.fraction(reps, RPE) × exp(slope × (e − 1) / 10 − fatigue × n)
///
/// with `e` = reps to failure (reps + 10 − RPE, clamped exactly as the chart clamps it) and `n`
/// the sets before. A single at RPE 10 (`e` = 1) as the first set is always the whole 1RM, so
/// with a curve the 1RM stays a true single; a negative slope means long sets are harder than the
/// chart says (lower weights for them, and the same set implies a higher 1RM). A fifth set of 5
/// at RPE 8 carries about 8 % less than the first at the general fatigue of 2 % per set: the
/// same RPE means a lighter weight once the sets before have tired the athlete. `standard`
/// (slope 0, `generalFatigue`) is the chart with the general fatigue.
///
/// Every reading of the chart that turns a 1RM into a weight or a set into a 1RM goes through
/// a curve: the weight suggestion, the implied 1RM of a set, the running estimate (#664), the
/// record test, the statistics and the export. Only the planned weights of later sets and the
/// measurements of the running estimate pass `priorSets`; the record test and a set's shown e1RM
/// read every set as a fresh one, so a tired set never becomes a record through the fatigue.
/// `Strain` stays on the chart (it is an effort scale of its own, and moving it would shift the
/// load of whole years).
nonisolated public struct LoadCurve: Equatable, Sendable {

    /// Change of the log share per 10 reps to failure. 0 for the chart.
    public var slope: Double
    /// Drop of the log share for every set of the same exercise done before that day (issue
    /// #1091): 0.02 = each further set carries about 2 % less at the same reps and RPE.
    public var fatigue: Double

    public init(slope: Double, fatigue: Double = LoadCurve.generalFatigue) {
        self.slope = slope
        self.fatigue = fatigue
    }

    /// The fatigue per set that holds without a personal one: about half an RPE point per set at
    /// the same weight (Helms 2018, Tuchscherer's fatigue percentages), and what straight sets in
    /// real logs show for main lifts.
    public static let generalFatigue = 0.02

    /// The general chart with the general fatigue.
    public static let standard = LoadCurve(slope: 0)

    /// Fraction of 1RM for `reps` at `rpe` under this curve, as the set after `priorSets` sets of
    /// the same exercise that day (0: a fresh set, and every reading that isn't about a planned
    /// later set). 0 for non-positive reps, like the chart.
    public func fraction(reps: Int, rpe: Double, priorSets: Int = 0) -> Double {
        let chart = RPETable.fraction(reps: reps, rpe: rpe)
        let exponent = slope * Self.feature(reps: reps, rpe: rpe) - fatigue * Double(max(priorSets, 0))
        guard chart > 0, exponent != 0 else { return chart }
        return chart * exp(exponent)
    }

    /// (e − 1) / 10, the curve's input: 0 for a single at RPE 10, 1.4 at the end of the chart.
    static func feature(reps: Int, rpe: Double) -> Double {
        (RPETable.repsToFailure(reps: reps, rpe: rpe) - 1) / 10
    }
}

// MARK: - Per athlete

/// The curves of an athlete's main lifts, as learned from their sets (`LoadCurve.learn`).
/// A variation reads the curve of its base lift; any other exercise, and a lift without
/// enough measured days, reads the chart.
nonisolated public struct LoadCurves: Equatable, Sendable {

    /// The learned curve of each main lift, by `Exercise.id`.
    public var lifts: [UUID: LoadCurve.Learned]

    public init(lifts: [UUID: LoadCurve.Learned] = [:]) {
        self.lifts = lifts
    }

    /// Everything on the chart: what code without an athlete's history (and every test that
    /// doesn't ask for a curve) reads.
    public static let standard = LoadCurves()

    /// The curve in force for the lift with `id` (a main lift's own id).
    public func curve(forLift id: UUID?) -> LoadCurve {
        guard let id, let learned = lifts[id] else { return .standard }
        return learned.curve
    }

    /// The curve in force for `metric`: a main lift's own, a variation's base lift's, else the
    /// chart.
    public func curve(for metric: Exercise?) -> LoadCurve {
        guard let metric, !lifts.isEmpty else { return .standard }
        return curve(forLift: Self.liftId(of: metric))
    }

    /// What was learned for the lift whose curve `metric` reads; nil without measured sets.
    public func learned(for metric: Exercise?) -> LoadCurve.Learned? {
        guard let metric, let id = Self.liftId(of: metric) else { return nil }
        return lifts[id]
    }

    /// The main lift whose curve `metric` reads: itself, or a variation's base.
    static func liftId(of metric: Exercise) -> UUID? {
        metric.kind == .mainLift ? metric.id : metric.oneRMBaseExerciseId
    }
}

// MARK: - Learning

nonisolated public extension LoadCurve {

    /// A measured lift count as personal from this many measured training days on; below, it
    /// reads the chart exactly as before #734.
    static let minimumPersonalDays = 20
    /// Only sets at this RPE or harder teach the curve: easier ones say more about the rating
    /// than about the curve.
    static let minimumLearningRPE = 7.0
    /// The prior spread of the athlete's shared slope …
    static let athleteSlopeDeviation = 0.08
    /// … and of each lift's own deviation from it. The small value pulls a lift with few sets
    /// towards the athlete's slope, and the athlete's towards 0 (the chart).
    static let liftSlopeDeviation = 0.04
    /// The steepest slope a curve takes either way. A rating habit far off the chart could teach
    /// more; past about +0.33 a longer set would no longer be lighter, and a double could come out
    /// above the 1RM.
    static let slopeLimit = 0.25

    /// The slope a learned `slope` puts in force: to three decimals (as the export writes it, so
    /// the export's readers compute what the app does) and within ±`slopeLimit`.
    static func slopeInForce(_ slope: Double) -> Double {
        min(max((slope * 1000).rounded() / 1000, -slopeLimit), slopeLimit)
    }

    /// The prior spread of the athlete's shared fatigue around `generalFatigue` …
    static let athleteFatigueDeviation = 0.01
    /// … and of each lift's own deviation from it.
    static let liftFatigueDeviation = 0.005
    /// The range a fatigue in force keeps: never a later set heavier than a fresh one, and never
    /// more than 6 % per set (the most any lift showed in real logs was about 3 %).
    static let fatigueLimit = 0.0...0.06

    /// The fatigue a learned `fatigue` puts in force: to three decimals, like `slopeInForce`, and
    /// within `fatigueLimit`.
    static func fatigueInForce(_ fatigue: Double) -> Double {
        min(max((fatigue * 1000).rounded() / 1000, fatigueLimit.lowerBound), fatigueLimit.upperBound)
    }

    /// What a learned curve says, for the line under a lift's 1RM figures (`Learned.reading`).
    nonisolated enum Reading: Equatable, Sendable {
        /// Still on the chart: `measuredDays` of `minimumPersonalDays` so far.
        case general(measuredDays: Int)
        /// Personal, and within half a percent of the chart at ten reps to failure.
        case matchesChart
        /// Personal: long sets carry `percent` % less than the chart says.
        case harder(percent: Int)
        /// Personal: long sets carry `percent` % more than the chart says.
        case easier(percent: Int)
    }

    /// What the learning says about one main lift.
    nonisolated struct Learned: Equatable, Sendable {
        /// The learned slope (the athlete's plus the lift's deviation).
        public var slope: Double
        /// One standard deviation of it.
        public var deviation: Double
        /// Calendar days with at least one measurement that taught the curve.
        public var measuredDays: Int
        /// The learned fatigue per set (the athlete's plus the lift's deviation, issue #1091) …
        public var fatigue: Double
        /// … and one standard deviation of it.
        public var fatigueDeviation: Double

        public init(
            slope: Double, deviation: Double, measuredDays: Int,
            fatigue: Double = LoadCurve.generalFatigue,
            fatigueDeviation: Double = LoadCurve.athleteFatigueDeviation
        ) {
            self.slope = slope
            self.deviation = deviation
            self.measuredDays = measuredDays
            self.fatigue = fatigue
            self.fatigueDeviation = fatigueDeviation
        }

        /// Whether the lift has enough measured days for its own curve.
        public var isPersonal: Bool { measuredDays >= LoadCurve.minimumPersonalDays }

        /// The curve in force: the learned one (`slopeInForce`, `fatigueInForce`) once personal,
        /// else the chart with the general fatigue.
        public var curve: LoadCurve {
            isPersonal
                ? LoadCurve(slope: LoadCurve.slopeInForce(slope), fatigue: LoadCurve.fatigueInForce(fatigue))
                : .standard
        }

        /// How much less (negative) or more a set of 10 reps to failure carries than the chart
        /// says under the slope in force (`slopeInForce`), as a share: −0.09 for "long sets are
        /// 9 % harder for you".
        public var shareAtTenRepsToFailure: Double { exp(LoadCurve.slopeInForce(slope) * 0.9) - 1 }

        /// What the curve says, for the line under a lift's 1RM figures.
        public var reading: LoadCurve.Reading {
            guard isPersonal else { return .general(measuredDays: measuredDays) }
            let share = shareAtTenRepsToFailure
            let percent = Int((abs(share) * 100).rounded())
            if percent == 0 { return .matchesChart }
            return share < 0 ? .harder(percent: percent) : .easier(percent: percent)
        }
    }

    /// The learned curves of the main lifts in `measurements` (by lift id), all of one athlete.
    ///
    /// One Kalman filter over every lift at once, in the logarithm. Its state is each lift's
    /// log 1RM, the athlete's shared slope and each lift's deviation from it, and the same pair
    /// for the fatigue per set (issue #1091); the slopes start at 0 (the chart) with spreads
    /// `athleteSlopeDeviation` and `liftSlopeDeviation`, the fatigue at `generalFatigue` with
    /// `athleteFatigueDeviation` and `liftFatigueDeviation`. A measurement (only RPE ≥
    /// `minimumLearningRPE`) reads log weight − log chart share = log 1RM + (shared + own slope) ×
    /// (e − 1) / 10 − (shared + own fatigue) × sets before, with the error of the running estimate
    /// (`Measurement.error`). Only a day rated set by set teaches the fatigue: a row of an old
    /// record carries one rating for all its sets, so its sets before are taken off with the
    /// fatigue learned so far and it teaches only the 1RM and the slope. Between
    /// days each log 1RM drifts by `OneRepMaxEstimate.driftPerDay` per square-root day, exactly
    /// like the running estimate. A lift's first measurement starts its log 1RM. The order is
    /// fixed (by day, then lift id, then the measurement's order within the day), so a history
    /// imported later gives the same curves as if it had been logged in order.
    static func learn(
        _ measurements: [UUID: [OneRepMaxEstimate.Measurement]], calendar: Calendar = .current
    ) -> [UUID: Learned] {
        let lifts = measurements.keys.sorted { $0.uuidString < $1.uuidString }
        guard !lifts.isEmpty else { return [:] }
        var events: [Event] = []
        var days = Array(repeating: Set<Date>(), count: lifts.count)
        for (index, lift) in lifts.enumerated() {
            for (order, measurement) in (measurements[lift] ?? []).enumerated()
            where measurement.isUsable && measurement.rpe >= minimumLearningRPE {
                let day = calendar.startOfDay(for: measurement.date)
                events.append(Event(day: day, lift: index, order: order, measurement: measurement))
                days[index].insert(day)
            }
        }
        events.sort { ($0.day, $0.lift, $0.order) < ($1.day, $1.lift, $1.order) }

        var filter = Filter(lifts: lifts.count)
        var lastDay: Date?
        for event in events {
            if let lastDay, event.day != lastDay {
                let elapsed = Double(max(0, calendar.dateComponents([.day], from: lastDay, to: event.day).day ?? 0))
                filter.drift(days: elapsed)
            }
            lastDay = event.day
            filter.update(lift: event.lift, event.measurement)
        }

        var result: [UUID: Learned] = [:]
        for (index, lift) in lifts.enumerated() where !days[index].isEmpty {
            let (slope, variance) = filter.slope(of: index)
            let (fatigue, fatigueVariance) = filter.fatigue(of: index)
            result[lift] = Learned(
                slope: slope, deviation: max(variance, 0).squareRoot(), measuredDays: days[index].count,
                fatigue: fatigue, fatigueDeviation: max(fatigueVariance, 0).squareRoot()
            )
        }
        return result
    }

    /// One measurement in the filter's order.
    nonisolated private struct Event {
        var day: Date
        var lift: Int
        var order: Int
        var measurement: OneRepMaxEstimate.Measurement
    }

    /// The joint filter's state: x = [log 1RM of each lift, shared slope, each lift's deviation,
    /// shared fatigue, each lift's deviation], P its covariance (row-major).
    nonisolated private struct Filter {
        let count: Int
        let size: Int
        var state: [Double]
        var covariance: [Double]
        var started: Set<Int> = []

        init(lifts: Int) {
            count = lifts
            size = 3 * lifts + 2
            state = Array(repeating: 0, count: size)
            covariance = Array(repeating: 0, count: size * size)
            covariance[shared * size + shared] = LoadCurve.athleteSlopeDeviation * LoadCurve.athleteSlopeDeviation
            state[sharedFatigue] = LoadCurve.generalFatigue
            covariance[sharedFatigue * size + sharedFatigue] =
                LoadCurve.athleteFatigueDeviation * LoadCurve.athleteFatigueDeviation
            for lift in 0..<lifts {
                let own = deviationIndex(lift)
                covariance[own * size + own] = LoadCurve.liftSlopeDeviation * LoadCurve.liftSlopeDeviation
                let fatigue = fatigueIndex(lift)
                covariance[fatigue * size + fatigue] = LoadCurve.liftFatigueDeviation * LoadCurve.liftFatigueDeviation
            }
        }

        var shared: Int { count }
        func deviationIndex(_ lift: Int) -> Int { count + 1 + lift }
        var sharedFatigue: Int { 2 * count + 1 }
        func fatigueIndex(_ lift: Int) -> Int { 2 * count + 2 + lift }

        mutating func drift(days: Double) {
            let step = days * OneRepMaxEstimate.driftPerDay * OneRepMaxEstimate.driftPerDay
            for lift in 0..<count {
                covariance[lift * size + lift] += step
            }
        }

        mutating func update(lift: Int, _ measurement: OneRepMaxEstimate.Measurement) {
            let chart = RPETable.fraction(reps: measurement.reps, rpe: measurement.rpe)
            guard chart > 0, measurement.weight > 0 else { return }
            var reading = log(measurement.weight) - log(chart)
            let feature = LoadCurve.feature(reps: measurement.reps, rpe: measurement.rpe)
            let noise = measurement.error * measurement.error
            let before = Double(max(measurement.priorSets, 0))
            var row = Array(repeating: 0.0, count: size)
            row[lift] = 1
            row[shared] = feature
            row[deviationIndex(lift)] = feature
            if measurement.ratedPerSet {
                row[sharedFatigue] = -before
                row[fatigueIndex(lift)] = -before
            } else {
                // One rating for a whole row: take its sets before off with the fatigue so far.
                reading += (state[sharedFatigue] + state[fatigueIndex(lift)]) * before
            }
            if started.contains(lift) {
                correct(row: row, reading: reading, noise: noise)
            } else {
                start(lift: lift, row: row, reading: reading, noise: noise)
            }
        }

        /// The lift's first measurement starts its log 1RM, given the slopes so far.
        private mutating func start(lift: Int, row: [Double], reading: Double, noise: Double) {
            started.insert(lift)
            var others = 0.0
            for index in 0..<size where index != lift { others += row[index] * state[index] }
            state[lift] = reading - others
            for index in 0..<size {
                covariance[lift * size + index] = 0
                covariance[index * size + lift] = 0
            }
            covariance[lift * size + lift] = noise
        }

        /// The Kalman step for one reading with observation `row` (h).
        private mutating func correct(row: [Double], reading: Double, noise: Double) {
            // P·h and h·P·h.
            var spread = Array(repeating: 0.0, count: size)
            for rowIndex in 0..<size {
                var sum = 0.0
                for column in 0..<size where row[column] != 0 {
                    sum += covariance[rowIndex * size + column] * row[column]
                }
                spread[rowIndex] = sum
            }
            var predicted = 0.0
            var predictedVariance = noise
            for index in 0..<size where row[index] != 0 {
                predicted += row[index] * state[index]
                predictedVariance += row[index] * spread[index]
            }
            guard predictedVariance > 0 else { return }
            let innovation = reading - predicted
            for index in 0..<size {
                state[index] += spread[index] / predictedVariance * innovation
            }
            for rowIndex in 0..<size {
                let gain = spread[rowIndex] / predictedVariance
                guard gain != 0 else { continue }
                for column in 0..<size {
                    covariance[rowIndex * size + column] -= gain * spread[column]
                }
            }
            symmetrize()
        }

        /// Keeps P symmetric against rounding.
        private mutating func symmetrize() {
            for rowIndex in 0..<size {
                for column in (rowIndex + 1)..<size {
                    let mean = (covariance[rowIndex * size + column] + covariance[column * size + rowIndex]) / 2
                    covariance[rowIndex * size + column] = mean
                    covariance[column * size + rowIndex] = mean
                }
            }
        }

        /// A lift's slope (shared + own deviation) and its variance.
        func slope(of lift: Int) -> (Double, Double) {
            sum(shared, deviationIndex(lift))
        }

        /// A lift's fatigue per set (shared + own deviation) and its variance.
        func fatigue(of lift: Int) -> (Double, Double) {
            sum(sharedFatigue, fatigueIndex(lift))
        }

        private func sum(_ first: Int, _ second: Int) -> (Double, Double) {
            let value = state[first] + state[second]
            let variance = covariance[first * size + first] + covariance[second * size + second]
                + 2 * covariance[first * size + second]
            return (value, variance)
        }
    }
}

// MARK: - From the models

@MainActor public extension LoadCurves {

    /// The learned curves of every main lift among `metrics`, one learning per athlete
    /// (`Exercise.profile`), so two athletes' lifts never share a slope. Computed from the whole
    /// history each time and never stored: a history imported later counts at once.
    ///
    /// `before`: only the sets of the calendar days before that date's day teach the curves. A
    /// training day reads its sets with the curves of the days before it, so a set is never
    /// judged with a curve it moved itself (as the record test's estimate, #704).
    static func learned(
        from metrics: [Exercise], before: Date? = nil, calendar: Calendar = .current
    ) -> LoadCurves {
        let lifts = metrics.filter { $0.kind == .mainLift }
        guard !lifts.isEmpty else { return .standard }
        let byAthlete = Dictionary(grouping: lifts) { $0.profile?.id }
        var result: [UUID: LoadCurve.Learned] = [:]
        for group in byAthlete.values {
            var measurements: [UUID: [OneRepMaxEstimate.Measurement]] = [:]
            for lift in group {
                let all = OneRepMaxEstimate.measurements(for: lift, calendar: calendar)
                guard let before else {
                    measurements[lift.id, default: []] += all
                    continue
                }
                let cutoff = calendar.startOfDay(for: before)
                measurements[lift.id, default: []] += all.filter { $0.date < cutoff }
            }
            result.merge(LoadCurve.learn(measurements, calendar: calendar)) { first, _ in first }
        }
        return LoadCurves(lifts: result)
    }

    /// The learned curves of `profile`'s main lifts: its exercises fetched from its context and
    /// filtered in memory, like every other per-profile read.
    static func learned(
        for profile: AthleteProfile?, before: Date? = nil, calendar: Calendar = .current
    ) -> LoadCurves {
        guard let profile else { return .standard }
        let all = (try? profile.modelContext?.fetch(FetchDescriptor<Exercise>())) ?? profile.exercises
        return learned(from: all.filter { $0.profile?.id == profile.id }, before: before, calendar: calendar)
    }
}

/// Learns an athlete's curves the first time a screen asks and keeps them while the screen lives
/// (held in its `@State`), so a body that renders many weights learns once and every row reads
/// the same curve. Never stored beyond that: the next screen learns from the whole history again.
/// A long-lived screen (a tab) passes a `token` that changes with the history, such as its count
/// of completed days, and learns again when it does.
@MainActor public final class LoadCurveMemo {
    private struct Key: Equatable {
        var profile: UUID?
        var token: Int
        var before: Date?
    }

    private var key: Key?
    private var learned: LoadCurves = .standard

    public init() {}

    /// The curves of `profile`, learned on the first call for it, `token` and `before` (see
    /// `LoadCurves.learned(from:before:calendar:)`).
    public func curves(for profile: AthleteProfile?, token: Int = 0, before: Date? = nil) -> LoadCurves {
        let wanted = Key(profile: profile?.id, token: token, before: before)
        if key == wanted { return learned }
        learned = LoadCurves.learned(for: profile, before: before)
        key = wanted
        return learned
    }
}
