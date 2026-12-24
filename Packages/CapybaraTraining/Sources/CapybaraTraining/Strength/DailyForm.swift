import Foundation

/// Day-form autoregulation for strength (issues #511, #1091): after every logged set of a
/// 1RM-based exercise, the day's level is read from the sets so far, and when it moves the
/// still-open sets' weight by at least one step, a weight for them is suggested. Only ever a
/// suggestion the athlete accepts or dismisses; nothing here writes to the plan or the log.
///
/// The day's level is the log distance of today's form from the plan. Each performed, rated set
/// is read against the row it was planned as: the 1RM its logged weight, reps and RPE imply
/// against the 1RM its planned weight, reps and RPE imply, both read with the lift's curve as the
/// set after the sets before it (so the planned fatigue is no surprise, and a set lifted exactly
/// as planned reads 0, whatever the rounding or an explicit plan weight). The level starts at 0
/// with a spread of `daySpread` and learns from these readings in order by a small Kalman filter
/// with the error of the running estimate (`OneRepMaxEstimate.Measurement.setError`). One set
/// moves it by at most `maximumMovePerSet` and at most one weight step: a set that was weak for
/// its own reasons (technique, a missed groove) never forces a big drop on its own, and only a
/// second set that says the same moves the weight further. An open set is suggested its planned
/// weight moved by the level, rounded to the step.
public enum DailyForm {

    /// The prior spread of the day's level around the plan: how much one day's form usually
    /// differs from the working 1RM (the real logs show about ±4 % per day).
    public static let daySpread = 0.03
    /// The most one logged set moves the day's level (a share of the weight).
    public static let maximumMovePerSet = 0.02

    /// A suggested weight for the open sets of one exercise.
    public struct Suggestion: Equatable {
        /// The last measured set's logged RPE and its row's target RPE.
        public let loggedRPE: Double
        public let targetRPE: Double
        /// How many performed sets the day's level was read from.
        public let measuredSets: Int
        /// The day's level: today's form against the plan − 1 (−0.02 for "2 % weaker today").
        public let dayLevel: Double
        /// Suggested weight (kg) per still-open `LoggedSet.id`: its planned weight moved by the
        /// day's level, rounded to the exercise's weight step.
        public let weights: [UUID: Double]
        /// The next open set and its suggested and currently shown weight — what the hint reads.
        public let nextSetID: UUID
        public let suggestedWeight: Double
        public let plannedWeight: Double

        /// True when the suggestion goes heavier than what is shown.
        public var isHeavier: Bool { suggestedWeight > plannedWeight }
    }

    /// The day's level read from an exercise's performed sets.
    struct DayLevel {
        /// Log share of today's form against the plan (0 = as planned).
        var level: Double
        /// How many sets it was read from, and the last of them.
        var measured: Int
        var last: LoggedSet?
    }

    /// The day's level after the performed sets of `exercise`, each read against its row's plan
    /// (`plannedWeight`, its reps and target RPE); `curve` is the lift's and `step` the exercise's
    /// weight step. A set whose row has no target RPE or planned weight says nothing.
    static func dayLevel(
        for exercise: PlannedExercise, curve: LoadCurve, step: Double, plannedWeight: (LoggedSet) -> Double?
    ) -> DayLevel {
        var level = 0.0
        var variance = daySpread * daySpread
        var measured = 0
        var last: LoggedSet?
        for set in exercise.performedSets {
            let plan = exercise.plan(for: set)
            guard let rpe = set.rpe, plan.rpe > 0, let planned = plannedWeight(set), planned > 0 else { continue }
            let priorSets = SetPosition.priorSets(beforeRow: set.setIndex, of: exercise)
            let logged = OneRepMaxEstimate.Measurement(
                date: .distantPast, weight: set.weight, reps: set.reps, rpe: rpe, curve: curve,
                priorSets: priorSets, ratedPerSet: true
            )
            let expected = OneRepMaxEstimate.Measurement(
                date: .distantPast, weight: planned, reps: plan.reps, rpe: plan.rpe, curve: curve,
                priorSets: priorSets, ratedPerSet: true
            )
            guard logged.isUsable, expected.isUsable else { continue }
            let reading = logged.logValue - expected.logValue
            let noise = logged.setError * logged.setError
            let gain = variance / (variance + noise)
            let limit = min(maximumMovePerSet, step > 0 ? step / set.weight : maximumMovePerSet)
            let move = gain * (reading - level)
            level += min(max(move, -limit), limit)
            variance *= 1 - gain
            measured += 1
            last = set
        }
        return DayLevel(level: level, measured: measured, last: last)
    }

    /// The suggestion for `exercise`, or nil when none applies:
    /// - only planned (not gym-added), loaded exercises on the 1RM path (main lift or variation)
    ///   whose weights derive from `oneRM` (`SessionSuggestions.plannedOneRM`);
    /// - at least one performed set with a usable rating on a row with a target RPE;
    /// - at least one open set is left that the athlete hasn't adjusted by hand (`excluding`, the
    ///   session's touched sets: their own value always wins) and whose row carries a target RPE,
    ///   and the next one's suggested weight differs from what it shows now (`staged`: a weight
    ///   staged from an earlier suggestion, else `plannedWeight`). Once taken, the suggestion
    ///   matches what is shown and stays quiet until a later set moves the day again.
    ///
    /// `plannedWeight` is each row's planned weight (an explicit target, else the 1RM-derived
    /// mid), never a staged one. `stepKg` is the athlete's global step; the exercise's own step
    /// wins (issue #510). `curves` are the athlete's `LoadCurves` (issue #734).
    public static func suggestion(
        for exercise: PlannedExercise,
        oneRM: Double?,
        stepKg: Double,
        excluding adjusted: Set<UUID> = [],
        staged: [UUID: Double] = [:],
        curves: LoadCurves = .standard,
        plannedWeight: (LoggedSet) -> Double?
    ) -> Suggestion? {
        guard exercise.plannedSets > 0,
              let oneRM, oneRM > 0,
              let metric = exercise.effectiveExercise,
              metric.isLoaded,
              metric.load != .bodyweightPlus,
              OneRepMax.treatAsMainLift(metric)
        else { return nil }
        let curve = curves.curve(for: metric)
        let step = metric.resolvedWeightStepKg(global: stepKg)
        let day = dayLevel(for: exercise, curve: curve, step: step, plannedWeight: plannedWeight)
        guard day.measured > 0, let last = day.last, let loggedRPE = last.rpe else { return nil }

        let open = exercise.sortedLoggedSets.filter {
            !TrainingSessionModel.isCompleted($0) && !adjusted.contains($0.id)
        }
        var weights: [UUID: Double] = [:]
        for set in open {
            // A row without a target RPE or a planned weight has nothing to move.
            guard exercise.plan(for: set).rpe > 0, let planned = plannedWeight(set), planned > 0
            else { continue }
            let moved = WeightSuggestion.rounded(planned * exp(day.level), to: step)
            guard moved > 0 else { continue }
            weights[set.id] = moved
        }
        guard let next = open.first(where: { weights[$0.id] != nil }),
              let suggested = weights[next.id],
              let shown = staged[next.id] ?? plannedWeight(next),
              abs(suggested - shown) > 1e-6
        else { return nil }
        return Suggestion(
            loggedRPE: loggedRPE, targetRPE: exercise.plan(for: last).rpe,
            measuredSets: day.measured, dayLevel: exp(day.level) - 1,
            weights: weights, nextSetID: next.id,
            suggestedWeight: suggested, plannedWeight: shown
        )
    }
}
