import Foundation

/// Day-form autoregulation for strength (issue #511): when the first working set of a 1RM-based
/// exercise feels clearly easier or harder than planned, suggest a weight for the sets still
/// open, derived from that set's own estimated 1RM. Only ever a suggestion the athlete accepts
/// or dismisses — nothing here writes to the plan or the log.
public enum DailyForm {

    /// How far (in RPE points) the logged RPE of the first working set must sit from its target
    /// before a suggestion appears.
    public static let rpeDeviationThreshold = 1.0

    /// A suggested weight for the open sets of one exercise.
    public struct Suggestion: Equatable {
        /// The first working set's logged and target RPE.
        public let loggedRPE: Double
        public let targetRPE: Double
        /// The estimated 1RM of the first working set the weights derive from.
        public let estimatedOneRM: Double
        /// Suggested weight (kg) per still-open `LoggedSet.id`, each from that row's own target
        /// reps and RPE, rounded to the exercise's weight step.
        public let weights: [UUID: Double]
        /// The next open set and its suggested and planned weight — what the hint reads.
        public let nextSetID: UUID
        public let suggestedWeight: Double
        public let plannedWeight: Double

        /// True when the first set felt easier than planned (logged RPE below target) — the
        /// suggestion then always goes heavier, else always lighter.
        public var isHeavier: Bool { loggedRPE < targetRPE }
    }

    /// The suggestion for `exercise`, or nil when none applies:
    /// - only planned (not gym-added), loaded exercises on the 1RM path (main lift or variation);
    /// - the first working set is the first performed set (lowest set index) — it must carry an
    ///   RPE and a target RPE, deviate by at least `rpeDeviationThreshold`, and pass the e1RM
    ///   rule (`OneRepMax.isReliableEstimate`: RPE ≥ 7, at most 8 reps);
    /// - at least one open set is left that the athlete hasn't adjusted by hand (`excluding`,
    ///   the session's touched sets — their own value always wins) and whose row carries a target
    ///   RPE, and the next one's suggested weight moves from its planned weight (`plannedWeight`)
    ///   in the direction the RPE says: heavier after an easier set, lighter after a harder one.
    ///   A weight lifted off-plan can put the estimate on the other side; then nothing is said.
    ///
    /// Because of the e1RM rule an "easier" hint needs a target of RPE 8 or more (a logged RPE 7
    /// at least one point under it); lighter-day hints work from any target. Intended: an easy
    /// set far from failure says little about the max.
    ///
    /// `stepKg` is the athlete's global step; the exercise's own step wins (issue #510). `curves`
    /// are the athlete's `LoadCurves` (issue #734): the set is read and the weights derived with
    /// the exercise's curve, the same the suggestion itself used.
    public static func suggestion(
        for exercise: PlannedExercise,
        stepKg: Double,
        excluding adjusted: Set<UUID> = [],
        curves: LoadCurves = .standard,
        plannedWeight: (LoggedSet) -> Double?
    ) -> Suggestion? {
        guard exercise.plannedSets > 0,
              let metric = exercise.effectiveExercise,
              metric.isLoaded,
              OneRepMax.treatAsMainLift(metric),
              let first = exercise.performedSets.min(by: { $0.setIndex < $1.setIndex }),
              let loggedRPE = first.rpe
        else { return nil }
        let targetRPE = exercise.plan(forSet: first.setIndex).rpe
        let curve = curves.curve(for: metric)
        guard targetRPE > 0,
              abs(loggedRPE - targetRPE) >= rpeDeviationThreshold - 1e-9,
              OneRepMax.isReliableEstimate(reps: first.reps, rpe: loggedRPE),
              let estimate = OneRepMax.estimated(weight: first.weight, reps: first.reps, rpe: loggedRPE, curve: curve)
        else { return nil }

        let step = metric.resolvedWeightStepKg(global: stepKg)
        let open = exercise.sortedLoggedSets.filter {
            !TrainingSessionModel.isCompleted($0) && !adjusted.contains($0.id)
        }
        var weights: [UUID: Double] = [:]
        for set in open {
            let plan = exercise.plan(forSet: set.setIndex)
            // A row without a target RPE has nothing to derive a weight for.
            guard plan.rpe > 0, let mid = WeightSuggestion.range(
                oneRM: estimate, reps: plan.reps, targetRPE: plan.rpe, increment: step, curve: curve
            )?.mid, mid > 0 else { continue }
            weights[set.id] = mid
        }
        guard let next = open.first(where: { weights[$0.id] != nil }),
              let suggested = weights[next.id],
              let planned = plannedWeight(next),
              loggedRPE < targetRPE ? suggested > planned : suggested < planned
        else { return nil }
        return Suggestion(
            loggedRPE: loggedRPE, targetRPE: targetRPE, estimatedOneRM: estimate,
            weights: weights, nextSetID: next.id,
            suggestedWeight: suggested, plannedWeight: planned
        )
    }
}
