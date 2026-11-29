import Foundation

/// The running 1RM estimate of a main lift (issue #664): what the athlete can lift right now,
/// worked out from every rated set instead of a maximum attempt, with a spread that says how
/// sure the figure is. Only computed, never stored.
///
/// - **Measurement.** A rated set implies a 1RM: weight ÷ the share its lift's `LoadCurve` gives
///   (the chart until the lift has a personal curve, issue #734), the same reading as
///   `OneRepMax.estimated`. The estimate therefore stays in the unit of the working 1RM: the 1RM
///   with which the curve matches the recent sets.
/// - **Weight of a measurement.** Not every set says as much. Its relative error is
///   `baseError` + `errorPerRepInReserve` for every rep left in the tank + `errorPerExtraRep` for
///   every rep beyond the first + `errorPerLaterGroup` for every group of sets done before it
///   that day (fatigue; at most `maximumCountedGroups`). A heavy single at RPE 9 counts about
///   eight times as much as a set of eight at RPE 6.
/// - **Filter.** The values are smoothed over time in the logarithm (a one-dimensional Kalman
///   filter): between two days the spread grows by `driftPerDay` per square-root day, so the
///   estimate follows real change within a few sessions, and without new sets it gets wider
///   instead of pretending to be current.
///
/// The constants were set before the first check against real history and not tuned on it; on
/// that history the filter predicted the next session's first rated set about a fifth better
/// than adopting the last day's best estimate.
nonisolated public enum OneRepMaxEstimate {

    // MARK: - Constants

    /// The lowest RPE a set may carry to count: `RPETable` clamps anything below to 6.
    public static let minimumRPE = RPETable.minRPE
    /// The most reps a set may carry to count.
    public static let maximumReps = 12
    /// The most reps to failure (reps + reps in reserve) a set may imply: where `RPETable` ends.
    public static let maximumRepsToFailure = 15.0
    /// Relative error of the best possible measurement (a single at RPE 10).
    static let baseError = 0.02
    static let errorPerRepInReserve = 0.01
    static let errorPerExtraRep = 0.004
    static let errorPerLaterGroup = 0.015
    static let maximumCountedGroups = 2
    /// Relative drift of the true value per square-root day.
    static let driftPerDay = 0.004
    /// The spread shown is this many standard deviations: an 80 % band.
    public static let bandDeviations = 1.28

    /// The days looked back for "how many sessions support the estimate".
    public static let supportWindowDays = 42
    /// A proposal needs at least this many measured days in the window …
    public static let minimumSupportDays = 3
    /// … the last of them at most this many days ago …
    public static let maximumAgeDays = 28
    /// … and the estimate at least this share away from the working 1RM.
    public static let proposalThreshold = 0.025

    // MARK: - Values

    /// One rated set, or a run of equal sets, as a measurement.
    nonisolated public struct Measurement: Equatable, Sendable {
        public var date: Date
        public var weight: Double
        public var reps: Int
        public var rpe: Double
        /// How many measured groups of sets came before it that day (0 = the day's first).
        public var group: Int
        /// The lift's curve the set is read with (issue #734).
        public var curve: LoadCurve

        public init(
            date: Date, weight: Double, reps: Int, rpe: Double, group: Int = 0, curve: LoadCurve = .standard
        ) {
            self.date = date
            self.weight = weight
            self.reps = reps
            self.rpe = rpe
            self.group = group
            self.curve = curve
        }

        /// Whether the set says anything about the max: a weight, 1 to `maximumReps` reps, an
        /// RPE of at least `minimumRPE`, and together no more than `maximumRepsToFailure`.
        public var isUsable: Bool {
            weight > 0 && reps > 0 && reps <= OneRepMaxEstimate.maximumReps
                && rpe >= OneRepMaxEstimate.minimumRPE && rpe <= RPETable.maxRPE
                && Double(reps) + (RPETable.maxRPE - rpe) <= OneRepMaxEstimate.maximumRepsToFailure
        }

        /// The natural logarithm of the 1RM the set implies.
        var logValue: Double { log(weight / curve.fraction(reps: reps, rpe: rpe)) }

        /// The relative error of that reading.
        var error: Double {
            OneRepMaxEstimate.baseError
                + OneRepMaxEstimate.errorPerRepInReserve * (RPETable.maxRPE - rpe)
                + OneRepMaxEstimate.errorPerExtraRep * Double(reps - 1)
                + OneRepMaxEstimate.errorPerLaterGroup
                    * Double(min(max(group, 0), OneRepMaxEstimate.maximumCountedGroups))
        }
    }

    /// The estimate after one measured day.
    nonisolated public struct State: Equatable, Sendable {
        /// The start of the calendar day.
        public var date: Date
        /// The estimate in kg.
        public var kilograms: Double
        /// One standard deviation as a share of the estimate (0.03 = 3 %).
        public var relativeDeviation: Double
        /// What that day's sets alone say, in kg: their weighted mean.
        public var dayReading: Double

        public init(date: Date, kilograms: Double, relativeDeviation: Double, dayReading: Double) {
            self.date = date
            self.kilograms = kilograms
            self.relativeDeviation = relativeDeviation
            self.dayReading = dayReading
        }

        /// Half the width of the band shown: "± 3 kg".
        public var band: Double { kilograms * relativeDeviation * OneRepMaxEstimate.bandDeviations }
    }

    /// The estimate as of a moment, with what it rests on.
    nonisolated public struct Current: Equatable, Sendable {
        public var kilograms: Double
        public var relativeDeviation: Double
        /// Measured days within `supportWindowDays`.
        public var supportDays: Int
        /// The last measured day.
        public var lastMeasured: Date

        public var band: Double { kilograms * relativeDeviation * OneRepMaxEstimate.bandDeviations }
    }

    // MARK: - Filter

    /// The estimate after every measured day, oldest first. Unusable measurements are left out;
    /// measurements of one calendar day form one state.
    public static func states(_ measurements: [Measurement], calendar: Calendar = .current) -> [State] {
        let usable = measurements.filter(\.isUsable)
        let byDay = Dictionary(grouping: usable) { calendar.startOfDay(for: $0.date) }
        var result: [State] = []
        var mean = 0.0
        var variance = 0.0
        for day in byDay.keys.sorted() {
            guard let sets = byDay[day], !sets.isEmpty else { continue }
            if let last = result.last {
                variance += elapsedDays(from: last.date, to: day, calendar: calendar) * driftPerDay * driftPerDay
            }
            var weightSum = 0.0
            var weightedLog = 0.0
            for set in sets {
                let noise = set.error * set.error
                weightSum += 1 / noise
                weightedLog += set.logValue / noise
                if result.isEmpty && variance == 0 {
                    // The very first measurement starts the filter.
                    mean = set.logValue
                    variance = noise
                } else {
                    let gain = variance / (variance + noise)
                    mean += gain * (set.logValue - mean)
                    variance *= 1 - gain
                }
            }
            result.append(State(
                date: day, kilograms: exp(mean), relativeDeviation: variance.squareRoot(),
                dayReading: exp(weightedLog / weightSum)
            ))
        }
        return result
    }

    /// The estimate as of `now`: the last state on or before it, its spread grown by the days
    /// since. nil without such a state.
    public static func current(_ states: [State], now: Date, calendar: Calendar = .current) -> Current? {
        let today = calendar.startOfDay(for: now)
        let past = states.filter { $0.date <= today }
        guard let last = past.last else { return nil }
        let grown = last.relativeDeviation * last.relativeDeviation
            + elapsedDays(from: last.date, to: today, calendar: calendar) * driftPerDay * driftPerDay
        let windowStart = calendar.date(byAdding: .day, value: -supportWindowDays, to: today) ?? today
        return Current(
            kilograms: last.kilograms, relativeDeviation: grown.squareRoot(),
            supportDays: past.filter { $0.date > windowStart }.count, lastMeasured: last.date
        )
    }

    /// Whole calendar days between two day starts (a clock change doesn't shorten a day).
    private static func elapsedDays(from start: Date, to end: Date, calendar: Calendar) -> Double {
        Double(max(0, calendar.dateComponents([.day], from: start, to: end).day ?? 0))
    }

    // MARK: - Proposal

    /// A suggestion to adopt the estimate as the working 1RM.
    nonisolated public struct Proposal: Equatable, Sendable {
        /// The working 1RM in force.
        public var working: Double
        /// The estimate, rounded to the 1RM step: what would be adopted.
        public var proposed: Double
        public var estimate: Current

        public var isLower: Bool { proposed < working }
    }

    /// The proposal for a lift whose working 1RM is `working`, or nil when none is due. One is
    /// due only when all of this holds:
    /// - at least `minimumSupportDays` measured days within `supportWindowDays`, the last at
    ///   most `maximumAgeDays` ago;
    /// - the estimate lies more than `proposalThreshold` and more than one standard deviation
    ///   from the working 1RM;
    /// - the last two measured days both read on that side of the working 1RM, so one bad (or
    ///   great) day never asks for a change;
    /// - rounded to `oneRMIncrement`, the estimate differs from the working 1RM.
    public static func proposal(
        working: Double, states: [State], now: Date, oneRMIncrement: Double,
        calendar: Calendar = .current
    ) -> Proposal? {
        guard working > 0, let estimate = current(states, now: now, calendar: calendar) else { return nil }
        let today = calendar.startOfDay(for: now)
        let oldest = calendar.date(byAdding: .day, value: -maximumAgeDays, to: today) ?? today
        guard estimate.supportDays >= minimumSupportDays, estimate.lastMeasured >= oldest else { return nil }
        let distance = log(estimate.kilograms / working)
        guard abs(distance) > proposalThreshold, abs(distance) > estimate.relativeDeviation else { return nil }
        let recent = states.filter { $0.date <= today }.suffix(2)
        guard recent.count == 2,
              recent.allSatisfy({ distance < 0 ? $0.dayReading < working : $0.dayReading > working })
        else { return nil }
        let proposed = WeightSuggestion.rounded(estimate.kilograms, to: oneRMIncrement)
        guard proposed > 0, proposed != working else { return nil }
        return Proposal(working: working, proposed: proposed, estimate: estimate)
    }

    /// Whether `proposal` should be shown again after the athlete declined a proposal of
    /// `declined` kg for the lift: only once it has moved on by at least one 1RM step.
    public static func isNews(_ proposal: Proposal, declined: Double?, oneRMIncrement: Double) -> Bool {
        guard let declined else { return true }
        return abs(proposal.proposed - declined) >= max(oneRMIncrement, 0) - 1e-9
            && proposal.proposed != declined
    }

    // MARK: - Record

    /// The upper edge of the estimate as it stood before the calendar day of `date`: the level a
    /// set's implied 1RM has to exceed to stand out from what the recent sets already say
    /// (issue #704). That day's own sets are left out, so a set is never measured against an
    /// estimate it moved. nil when the estimate isn't well supported then (fewer than
    /// `minimumSupportDays` measured days within `supportWindowDays`, or the last more than
    /// `maximumAgeDays` before): then there is nothing to stand out from.
    public static func recordCeiling(
        _ states: [State], before date: Date, calendar: Calendar = .current
    ) -> Double? {
        let day = calendar.startOfDay(for: date)
        let oldest = calendar.date(byAdding: .day, value: -maximumAgeDays, to: day) ?? day
        guard let estimate = current(states.filter { $0.date < day }, now: day, calendar: calendar),
              estimate.supportDays >= minimumSupportDays, estimate.lastMeasured >= oldest
        else { return nil }
        return estimate.kilograms + estimate.band
    }

    /// Whether a set stands out above `ceiling` (`recordCeiling`): the 1RM it implies
    /// (`OneRepMax.estimated`) lies above it. Always true without a ceiling. The second half of
    /// the record test next to `OneRepMax.newRecord`, shared by the in-session celebration, the
    /// ★ in the history and the offers of an imported weekly sheet, so they keep agreeing. `curve`
    /// must be the one the ceiling's estimate was read with.
    public static func standsOut(
        weight: Double, reps: Int, rpe: Double, above ceiling: Double?, curve: LoadCurve = .standard
    ) -> Bool {
        guard let ceiling else { return true }
        guard let implied = OneRepMax.estimated(weight: weight, reps: reps, rpe: rpe, curve: curve) else {
            return false
        }
        return implied > ceiling
    }

    /// What a set has to beat to be a record: the half that comes from the lift's history.
    nonisolated public struct RecordBar: Equatable, Sendable {
        /// The 1RM the set is compared with (`OneRepMax.newRecord`'s `current`).
        public var baseline: Double
        /// The estimate's upper edge the set must also lie above (`recordCeiling`); nil without
        /// a supported estimate.
        public var ceiling: Double?
        /// The lift's curve (issue #734), which the whole test reads the set with.
        public var curve: LoadCurve

        public init(baseline: Double, ceiling: Double? = nil, curve: LoadCurve = .standard) {
            self.baseline = baseline
            self.ceiling = ceiling
            self.curve = curve
        }
    }

    /// A lift's history as the record test reads it: its measurements and the estimate after
    /// every measured day, read with the lift's curve.
    nonisolated public struct RecordHistory: Equatable, Sendable {
        public var measurements: [Measurement]
        public var states: [State]
        /// The lift's curve (issue #734): the measurements are read with it, and the bar carries it.
        public var curve: LoadCurve

        public static let none = RecordHistory(measurements: [])

        /// `curve` replaces each measurement's own.
        public init(measurements: [Measurement], curve: LoadCurve = .standard, calendar: Calendar = .current) {
            let read = measurements.map { measurement -> Measurement in
                var copy = measurement
                copy.curve = curve
                return copy
            }
            self.measurements = read
            self.curve = curve
            self.states = OneRepMaxEstimate.states(read, calendar: calendar)
        }

        /// The highest 1RM a reliable set (`OneRepMax.isReliableEstimate`) implied on the
        /// `supportWindowDays` calendar days before the day of `date`; nil without one.
        public func recentBest(before date: Date, calendar: Calendar = .current) -> Double? {
            let day = calendar.startOfDay(for: date)
            let start = calendar.date(byAdding: .day, value: -OneRepMaxEstimate.supportWindowDays, to: day) ?? day
            return measurements
                .filter { $0.date < day && $0.date > start && $0.isUsable }
                .filter { OneRepMax.isReliableEstimate(reps: $0.reps, rpe: $0.rpe) }
                .compactMap { OneRepMax.estimated(weight: $0.weight, reps: $0.reps, rpe: $0.rpe, curve: curve) }
                .max()
        }

        /// The bar for a set on the day of `date` (issues #704, #708). `tracked` is the tracked
        /// max in force and `source` where it came from. A max that was adopted from the estimate
        /// says what the athlete lifts on an ordinary day, so beating it is no record: the
        /// baseline is then the higher of it and the best of the last six weeks (`recentBest`).
        public func bar(
            tracked: Double, source: OneRMSource?, before date: Date, calendar: Calendar = .current
        ) -> RecordBar {
            var baseline = tracked
            if source == .estimated, let best = recentBest(before: date, calendar: calendar) {
                baseline = max(tracked, best)
            }
            return RecordBar(
                baseline: baseline, ceiling: OneRepMaxEstimate.recordCeiling(states, before: date, calendar: calendar),
                curve: curve
            )
        }
    }
}

// MARK: - From the models

@MainActor public extension OneRepMaxEstimate {

    /// The measurements of `exercise` over its whole history: the same completed days and slots
    /// the all-time history reads (`Exercise.effectiveHistorySlots`). Sets done one after the
    /// other with the same weight and reps form one group and give one measurement, read from
    /// the first of them with a usable rating: later sets of a group measure fatigue, and old
    /// records often hold one rating for the whole group. A group without such a set (an unrated
    /// ramp-up) gives none and doesn't count as fatigue for the groups after it. Empty for
    /// anything but loaded reps. Each is read with `curve` (the lift's, issue #734).
    static func measurements(
        for exercise: Exercise, curve: LoadCurve = .standard, calendar: Calendar = .current
    ) -> [Measurement] {
        guard exercise.isLoaded, exercise.target == .reps else { return [] }
        var byDay: [Date: [LoggedSet]] = [:]
        for slot in exercise.effectiveHistorySlots {
            guard let day = slot.day, day.status == .completed else { continue }
            byDay[calendar.startOfDay(for: day.date), default: []] += slot.performedSets
        }
        var result: [Measurement] = []
        for (date, pooled) in byDay {
            let sets = pooled.sorted { lhs, rhs in
                (lhs.exercise?.day?.date ?? date, lhs.exercise?.sortOrder ?? 0, lhs.setIndex)
                    < (rhs.exercise?.day?.date ?? date, rhs.exercise?.sortOrder ?? 0, rhs.setIndex)
            }
            var measuredGroups = 0
            var groupWeight = -1.0
            var groupReps = -1
            var groupMeasured = false
            for set in sets {
                if set.weight != groupWeight || set.reps != groupReps {
                    groupWeight = set.weight
                    groupReps = set.reps
                    groupMeasured = false
                }
                guard !groupMeasured, let rpe = set.rpe else { continue }
                let measurement = Measurement(
                    date: date, weight: set.weight, reps: set.reps, rpe: rpe, group: measuredGroups, curve: curve
                )
                guard measurement.isUsable else { continue }
                groupMeasured = true
                measuredGroups += 1
                result.append(measurement)
            }
        }
        return result.sorted { ($0.date, $0.group) < ($1.date, $1.group) }
    }

    /// The history the record test reads for `exercise`, with its curve from `curves`.
    static func recordHistory(
        for exercise: Exercise, curves: LoadCurves = .standard, calendar: Calendar = .current
    ) -> RecordHistory {
        RecordHistory(
            measurements: measurements(for: exercise, calendar: calendar),
            curve: curves.curve(for: exercise), calendar: calendar
        )
    }

    /// The estimate of `exercise` after every measured day, oldest first, read with its curve
    /// from `curves`.
    static func states(
        for exercise: Exercise, curves: LoadCurves = .standard, calendar: Calendar = .current
    ) -> [State] {
        states(measurements(for: exercise, curve: curves.curve(for: exercise), calendar: calendar), calendar: calendar)
    }
}

// MARK: - Per lift

@MainActor public extension OneRepMaxEstimate {

    /// One main lift's estimate next to its working 1RM.
    nonisolated struct LiftEstimate: Identifiable, Equatable, Sendable {
        /// The `Exercise.id`.
        public let id: UUID
        public let name: String
        /// The working 1RM in force (block-aware, `OneRepMax.effective`); nil when none is set.
        public let working: Double?
        public let current: Current
        /// The proposal to adopt the estimate, when one is due.
        public let proposal: Proposal?
    }

    /// The estimate of each of `lifts` that has one, in the given order. `snapshot` is the 1RM
    /// snapshot in force and `block` the block whose frozen 1RMs apply (the one being trained),
    /// as in `OneRepMax.effective(for:allMetrics:block:snapshot:)`; `curves` the athlete's
    /// `LoadCurves`.
    static func liftEstimates(
        _ lifts: [Exercise], allMetrics: [Exercise], snapshot: StrengthSnapshot?, block: TrainingBlock?,
        oneRMIncrement: Double, curves: LoadCurves = .standard, now: Date = Date(), calendar: Calendar = .current
    ) -> [LiftEstimate] {
        lifts.compactMap { lift in
            let history = Self.states(for: lift, curves: curves, calendar: calendar)
            guard let estimate = Self.current(history, now: now, calendar: calendar) else { return nil }
            let working = OneRepMax.effective(for: lift, allMetrics: allMetrics, block: block, snapshot: snapshot)
            let due = working.flatMap {
                Self.proposal(
                    working: $0, states: history, now: now, oneRMIncrement: oneRMIncrement, calendar: calendar
                )
            }
            return LiftEstimate(id: lift.id, name: lift.name, working: working, current: estimate, proposal: due)
        }
    }
}
