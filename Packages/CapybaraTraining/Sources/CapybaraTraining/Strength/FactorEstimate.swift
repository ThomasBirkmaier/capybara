import Foundation
import SwiftData

/// A variation's 1RM factor learned from the athlete's own sets (issue #735).
///
/// A variation's 1RM is its base lift's 1RM × the entered factor (`OneRepMax.effective`). The
/// catalog's factors fit the average lifter; for some athletes a few lie far off (a pin squat
/// that is 0.93 of the squat, not 0.80). Every day the variation has reliable sets
/// (`OneRepMax.isReliableEstimate`) measures the factor: what those sets imply, read with the
/// base lift's load curve (#734), against the base lift's running estimate (#664) as it stood
/// before that day. A small filter in the logarithm starts at the entered factor, so a right
/// catalog value stays where it is, and the app only proposes a new one when the sets clearly
/// disagree. Nothing is stored: computed from the whole history each time, so an imported
/// history counts at once; only a factor the athlete adopts is saved, as before.
nonisolated public enum FactorEstimate {

    /// The prior spread around the entered factor (log, ≈ ±8 %).
    static let priorDeviation = 0.08
    /// How far the factor may wander per square-root day (technique changes slowly).
    static let driftPerDay = 0.002
    /// A base estimate older than this before the variation's day measures nothing.
    static let maximumBaseAgeDays = OneRepMaxEstimate.supportWindowDays
    /// A proposal needs at least this many measured days …
    public static let minimumDays = 6
    /// … and a learned factor further than this share (and than one deviation) from the entered.
    public static let proposalThreshold = 0.03
    /// Factors are proposed to this step.
    public static let factorStep = 0.01

    /// What the variation's sets say about its factor.
    nonisolated public struct Learned: Equatable, Sendable {
        /// The learned factor.
        public var factor: Double
        /// One standard deviation, as a share of the factor (0.03 = 3 %).
        public var deviation: Double
        /// Calendar days whose sets measured the factor.
        public var measuredDays: Int

        public init(factor: Double, deviation: Double, measuredDays: Int) {
            self.factor = factor
            self.deviation = deviation
            self.measuredDays = measuredDays
        }
    }

    /// One measured day: the log of what the variation's sets imply and its variance.
    nonisolated struct Day: Equatable, Sendable {
        var date: Date
        var logValue: Double
        var variance: Double
    }

    /// The variation's measured days from its `measurements` (read with the base lift's curve):
    /// only reliable sets, per calendar day the error-weighted mean of their logs, with the
    /// variance of the day's most precise set (the sets of one day are not independent).
    static func days(
        _ measurements: [OneRepMaxEstimate.Measurement], calendar: Calendar = .current
    ) -> [Day] {
        let reliable = measurements.filter {
            $0.isUsable && OneRepMax.isReliableEstimate(reps: $0.reps, rpe: $0.rpe)
        }
        let byDay = Dictionary(grouping: reliable) { calendar.startOfDay(for: $0.date) }
        return byDay.keys.sorted().compactMap { date in
            guard let sets = byDay[date], !sets.isEmpty else { return nil }
            var weightSum = 0.0
            var weighted = 0.0
            var smallest = Double.infinity
            for set in sets {
                // The set's own error: the day already counts as one (issue #1091).
                let noise = set.setError * set.setError
                weightSum += 1 / noise
                weighted += set.logValue / noise
                smallest = min(smallest, noise)
            }
            return Day(date: date, logValue: weighted / weightSum, variance: smallest)
        }
    }

    /// The factor learned from the variation's `days` against the base lift's estimate
    /// `baseStates` (oldest first), starting at `entered`. nil when `entered` isn't positive or
    /// no day could be measured.
    static func learn(
        entered: Double, days: [Day], baseStates: [OneRepMaxEstimate.State], calendar: Calendar = .current
    ) -> Learned? {
        guard entered > 0 else { return nil }
        var mean = log(entered)
        var variance = priorDeviation * priorDeviation
        var lastDay: Date?
        var measured = 0
        for day in days {
            guard let base = baseStates.last(where: { $0.date < day.date }) else { continue }
            let baseAge = elapsedDays(from: base.date, to: day.date, calendar: calendar)
            guard baseAge <= Double(maximumBaseAgeDays) else { continue }
            if let lastDay {
                variance += elapsedDays(from: lastDay, to: day.date, calendar: calendar) * driftPerDay * driftPerDay
            }
            lastDay = day.date
            let baseVariance = base.relativeDeviation * base.relativeDeviation
                + baseAge * OneRepMaxEstimate.driftPerDay * OneRepMaxEstimate.driftPerDay
            let reading = day.logValue - log(base.kilograms)
            let noise = day.variance + baseVariance
            let gain = variance / (variance + noise)
            mean += gain * (reading - mean)
            variance *= 1 - gain
            measured += 1
        }
        guard measured > 0 else { return nil }
        return Learned(factor: exp(mean), deviation: variance.squareRoot(), measuredDays: measured)
    }

    /// A suggestion to adopt the learned factor.
    nonisolated public struct Proposal: Equatable, Sendable {
        /// The factor in force.
        public var entered: Double
        /// The learned factor, to `factorStep`: what would be adopted.
        public var proposed: Double
    }

    /// The proposal for a variation whose entered factor is `entered`, or nil when none is due:
    /// at least `minimumDays` measured days, the learned factor further than `proposalThreshold`
    /// and than one deviation from `entered`, and still different once rounded.
    public static func proposal(entered: Double, learned: Learned) -> Proposal? {
        guard entered > 0, learned.measuredDays >= minimumDays else { return nil }
        let distance = abs(log(learned.factor / entered))
        guard distance > proposalThreshold, distance > learned.deviation else { return nil }
        let proposed = rounded(learned.factor)
        guard proposed > 0, abs(proposed - entered) > 1e-9 else { return nil }
        return Proposal(entered: entered, proposed: proposed)
    }

    /// Whether `proposal` should be shown again after the athlete declined `declined`: only once
    /// it has moved on by at least two factor steps.
    public static func isNews(_ proposal: Proposal, declined: Double?) -> Bool {
        guard let declined else { return true }
        return abs(proposal.proposed - declined) >= 2 * factorStep - 1e-9
    }

    /// The proposal to show for a variation whose entered factor is `entered`: `proposal` unless
    /// the athlete declined it (`declined`, the declined value, and `declinedEntered`, the factor
    /// it was offered against) and it hasn't moved on since. A decline against another entered
    /// factor no longer counts: the question is a new one.
    public static func offer(
        _ proposal: Proposal?, entered: Double, declined: Double?, declinedEntered: Double?
    ) -> Proposal? {
        guard let proposal else { return nil }
        let standing = declinedEntered.map { abs($0 - entered) < 1e-6 } == true ? declined : nil
        return isNews(proposal, declined: standing) ? proposal : nil
    }

    /// `factor` to `factorStep`.
    public static func rounded(_ factor: Double) -> Double {
        (factor / factorStep).rounded() * factorStep
    }

    private static func elapsedDays(from start: Date, to end: Date, calendar: Calendar) -> Double {
        Double(max(0, calendar.dateComponents([.day], from: start, to: end).day ?? 0))
    }
}

// MARK: - From the models

@MainActor public extension FactorEstimate {

    /// One variation's learned factor next to the entered one.
    nonisolated struct VariationFactor: Identifiable, Equatable, Sendable {
        /// The variation's `Exercise.id`.
        public let id: UUID
        public let name: String
        /// The base lift's `Exercise.id`.
        public let baseId: UUID
        /// The factor in force.
        public let entered: Double
        public let learned: Learned
        /// The proposal to adopt the learned factor, when one is due.
        public let proposal: Proposal?
    }

    /// Whether `metric` is a variation whose factor can be learned: loaded reps, with a factor
    /// and a main lift as its base among `metrics`.
    static func isLearnable(_ metric: Exercise, among metrics: [Exercise]) -> Bool {
        guard metric.kind == .variation, metric.isLoaded, metric.target == .reps,
              let baseId = metric.oneRMBaseExerciseId, let factor = metric.oneRMFactor, factor > 0
        else { return false }
        return metrics.contains { $0.id == baseId && $0.kind == .mainLift }
    }

    /// The learned factor of every variation among `metrics` that has measured days, by id.
    /// `curves` are the athlete's load curves; the variation's sets and the base lift's estimate
    /// both read the base lift's curve.
    static func variationFactors(
        _ metrics: [Exercise], curves: LoadCurves, calendar: Calendar = .current
    ) -> [UUID: VariationFactor] {
        let byId = Dictionary(metrics.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var baseStates: [UUID: [OneRepMaxEstimate.State]] = [:]
        var result: [UUID: VariationFactor] = [:]
        for variation in metrics where isLearnable(variation, among: metrics) {
            guard let baseId = variation.oneRMBaseExerciseId, let base = byId[baseId] else { continue }
            let states = baseStates[baseId] ?? OneRepMaxEstimate.states(for: base, curves: curves, calendar: calendar)
            baseStates[baseId] = states
            result[variation.id] = variationFactor(
                of: variation, baseStates: states, curves: curves, calendar: calendar
            )
        }
        return result
    }

    /// The learned factor of one `variation` whose base lift is among `metrics`; nil when it
    /// isn't learnable (`isLearnable`) or has no measured day.
    static func variationFactor(
        of variation: Exercise, among metrics: [Exercise], curves: LoadCurves, calendar: Calendar = .current
    ) -> VariationFactor? {
        guard isLearnable(variation, among: metrics),
              let base = metrics.first(where: { $0.id == variation.oneRMBaseExerciseId }) else { return nil }
        let states = OneRepMaxEstimate.states(for: base, curves: curves, calendar: calendar)
        return variationFactor(of: variation, baseStates: states, curves: curves, calendar: calendar)
    }

    private static func variationFactor(
        of variation: Exercise, baseStates: [OneRepMaxEstimate.State], curves: LoadCurves, calendar: Calendar
    ) -> VariationFactor? {
        guard let baseId = variation.oneRMBaseExerciseId, let entered = variation.oneRMFactor else { return nil }
        let measurements = OneRepMaxEstimate.measurements(
            for: variation, curve: curves.curve(for: variation), calendar: calendar
        )
        guard let learned = learn(
            entered: entered, days: days(measurements, calendar: calendar), baseStates: baseStates, calendar: calendar
        ) else { return nil }
        return VariationFactor(
            id: variation.id, name: variation.name, baseId: baseId, entered: entered, learned: learned,
            proposal: proposal(entered: entered, learned: learned)
        )
    }

    /// The learned factors of `profile`'s variations, with its load curves.
    static func variationFactors(
        for profile: AthleteProfile?, calendar: Calendar = .current
    ) -> [UUID: VariationFactor] {
        guard let profile else { return [:] }
        let all = (try? profile.modelContext?.fetch(FetchDescriptor<Exercise>())) ?? profile.exercises
        let own = all.filter { $0.profile?.id == profile.id }
        return variationFactors(own, curves: LoadCurves.learned(from: own, calendar: calendar), calendar: calendar)
    }
}
