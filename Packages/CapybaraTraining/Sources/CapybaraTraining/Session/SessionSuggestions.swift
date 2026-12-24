import Foundation

/// Pure derivations for a live training session: the suggested working-weight range for one
/// set plan, the planned tonnage of a whole training day, and the weight lifted for a set in
/// the preceding week. All read only their explicit parameters — no SwiftData context, no
/// `@Query` — so `TrainingSessionScreen` can call them with its own query results and stay the
/// sole place that touches the model context.
nonisolated public enum SessionSuggestions {

    // swiftlint:disable function_parameter_count
    /// Computed 1RM range for one set plan — ONLY for planned exercises with an effective 1RM
    /// (main lifts and their variations via base × factor, see `OneRepMax`). Gym-added
    /// exercises (`plannedSets` 0) never get one: their plan is the editable per-set target
    /// (`WeightSuggestion.range` would bail on reps 0 anyway; this states the intent).
    ///
    /// `increment` is the athlete's global step; the suggestion rounds to the exercise's own step
    /// when it has one (`Exercise.resolvedWeightStepKg(global:)`, issue #510).
    ///
    /// Takes the already-resolved governing `snapshot` rather than a date + the full snapshot
    /// array — a caller looping over many set plans for the same day resolves the snapshot once
    /// and passes it down instead of re-sorting the snapshot history on every row.
    ///
    /// `curves` are the athlete's `LoadCurves` (issue #734), learned once per screen. `priorSets`
    /// are the sets of the same exercise before this row that day (issue #1091,
    /// `SetPosition.priorSets(beforeRow:of:)`): a later row at the same RPE gets less weight. 0
    /// reads the row as a fresh set.
    public static func range(
        for exercise: PlannedExercise,
        plan: SetPlan,
        allMetrics: [Exercise],
        snapshot: StrengthSnapshot?,
        block: TrainingBlock?,
        increment: Double,
        curves: LoadCurves = .standard,
        priorSets: Int = 0
    ) -> WeightSuggestion.Range? {
        guard exercise.plannedSets > 0,
              let oneRM = plannedOneRM(for: exercise, allMetrics: allMetrics, snapshot: snapshot, block: block),
              let metric = exercise.effectiveExercise else { return nil }
        return WeightSuggestion.range(
            oneRM: oneRM, reps: plan.reps, targetRPE: plan.rpe,
            increment: metric.resolvedWeightStepKg(global: increment),
            curve: curves.curve(for: metric), priorSets: priorSets
        )
    }

    /// The suggested range for row `index` of `exercise`: that row's plan, read after the sets
    /// before it that day (`SetPosition.priorSets(beforeRow:of:)`). What every screen that shows
    /// a planned row's weight asks.
    public static func range(
        for exercise: PlannedExercise,
        row index: Int,
        allMetrics: [Exercise],
        snapshot: StrengthSnapshot?,
        block: TrainingBlock?,
        increment: Double,
        curves: LoadCurves = .standard
    ) -> WeightSuggestion.Range? {
        range(
            for: exercise, plan: exercise.plan(forSet: index), allMetrics: allMetrics, snapshot: snapshot,
            block: block, increment: increment, curves: curves,
            priorSets: SetPosition.priorSets(beforeRow: index, of: exercise)
        )
    }

    /// The 1RM the planned weights of `exercise` derive from (`OneRepMax.effective`), nil when
    /// they derive from none: a gym-added slot (`plannedSets` 0) or bodyweight + weight (issue
    /// #430: the added weight is athlete-chosen, and even a base 1RM must not leak in).
    public static func plannedOneRM(
        for exercise: PlannedExercise, allMetrics: [Exercise], snapshot: StrengthSnapshot?, block: TrainingBlock?
    ) -> Double? {
        guard exercise.plannedSets > 0, let metric = exercise.effectiveExercise,
              metric.load != .bodyweightPlus else { return nil }
        return OneRepMax.effective(for: metric, allMetrics: allMetrics, block: block, snapshot: snapshot)
    }

    /// Convenience overload resolving the governing snapshot from `date`/`snapshots` before
    /// delegating to `range(for:plan:allMetrics:snapshot:block:increment:)`.
    ///
    /// The parameter list is deliberately flat rather than grouped into a context struct: every
    /// implicit dependency of the old inline `TrainingSessionScreen` method becomes an explicit
    /// input here, so this stays callable without a `ModelContext`/`@Query`.
    public static func range(
        for exercise: PlannedExercise,
        plan: SetPlan,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        block: TrainingBlock?,
        date: Date,
        increment: Double,
        curves: LoadCurves = .standard,
        priorSets: Int = 0
    ) -> WeightSuggestion.Range? {
        range(
            for: exercise, plan: plan, allMetrics: allMetrics,
            snapshot: PhysiologyResolver.snapshot(for: date, in: snapshots),
            block: block, increment: increment, curves: curves, priorSets: priorSets
        )
    }
    // swiftlint:enable function_parameter_count

    /// The logged values for the **same set of the same exercise in the immediately preceding
    /// week** — the previous cycle of the block (cycles are this app's weeks). Each field is a
    /// quiet reference shown next to the live set's own value, `nil` per-field when that value
    /// isn't meaningful to show (so the row never has to decide whether a `0` is worth
    /// rendering).
    public struct PreviousWeekSet: Equatable, Sendable {
        /// `nil` when the counterpart's weight was `<= 0`.
        public let weight: Double?
        /// `nil` when the counterpart's reps were `<= 0`.
        public let reps: Int?
        /// `nil` when the counterpart had none.
        public let rpe: Double?
        /// `nil` when the counterpart's duration was `nil`/`<= 0`.
        public let durationSeconds: Double?

        public init(weight: Double?, reps: Int?, rpe: Double?, durationSeconds: Double?) {
            self.weight = weight
            self.reps = reps
            self.rpe = rpe
            self.durationSeconds = durationSeconds
        }
    }

    /// The whole `PreviousWeekSet` reads `nil` — the UI renders no reference at all — in every
    /// case the user has nothing comparable to look back on:
    /// - first week of the block (no previous cycle),
    /// - a set spontaneously added this week that had no counterpart last week,
    /// - a set that was skipped last week (measurement value `<= 0`, `isSkipped` — measurement-
    ///   aware, so a bodyweight counterpart with 0 reps or a `.time` counterpart with 0 duration
    ///   reads as skipped too, not just an unperformed loaded set),
    /// - the exercise wasn't performed / present in last week's matching day.
    ///
    /// Matching walks the model graph: previous cycle → the same strength session there
    /// (`WeekCounterpart`) → the planned exercise with the same *effective* identity (so a
    /// substitution is compared like for like) → the logged set standing for the same planned set
    /// (`planIndex`).
    public static func previousWeekSet(
        for set: LoggedSet,
        exercise: PlannedExercise
    ) -> PreviousWeekSet? {
        guard let day = exercise.day,
              let cycle = day.cycle,
              let block = cycle.block else { return nil }

        // Previous week = the cycle immediately before this one in the block's order.
        let cycles = block.sortedCycles
        guard let cycleIndex = cycles.firstIndex(where: { $0.id == cycle.id }),
              cycleIndex > 0 else { return nil }
        let previousCycle = cycles[cycleIndex - 1]

        // The same session of last week (review 15): same weekday, else same place among the
        // strength days; rides never shift it.
        guard let previousDay = WeekCounterpart.strengthDay(matching: day, in: previousCycle) else { return nil }

        // Same exercise (by effective identity) and the same set index; skipped sets read "—".
        guard let exerciseId = exercise.effectiveExercise?.id,
              let previousExercise = previousDay.sortedExercises.first(where: {
                  $0.effectiveExercise?.id == exerciseId
              }),
              let previousSet = previousExercise.loggedSets.first(where: {
                  $0.planIndex == set.planIndex
              }),
              !previousSet.isSkipped else { return nil }
        return PreviousWeekSet(
            weight: previousSet.weight > 0 ? previousSet.weight : nil,
            reps: previousSet.reps > 0 ? previousSet.reps : nil,
            rpe: previousSet.rpe,
            durationSeconds: (previousSet.durationSeconds ?? 0) > 0 ? previousSet.durationSeconds : nil
        )
    }

    /// Σ over all planned set rows of a training day: reps × (target-range mid, else the row's
    /// manual weight). Non-loaded exercises (see `SetLoad`) are excluded entirely —
    /// must agree with `TonnageDistribution.plannedTonnage`, which this duplicates rather than
    /// calls (this loop is per-day, that one per-exercise).
    ///
    /// Resolves the day's governing snapshot ONCE (`PhysiologyResolver.snapshot(for:in:)`) before
    /// the reduce, rather than once per set plan.
    public static func plannedTonnage(
        day: TrainingDay,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        block: TrainingBlock?,
        increment: Double,
        curves: LoadCurves = .standard
    ) -> Double {
        let snapshot = PhysiologyResolver.snapshot(for: day.date, in: snapshots)
        return day.sortedExercises.reduce(0) { total, exercise in
            guard exercise.effectiveExercise?.isLoaded ?? true else { return total }
            return total + exercise.resolvedSetPlans.enumerated().reduce(0) { sum, row in
                let (index, plan) = row
                let weight = range(
                    for: exercise, plan: plan, allMetrics: allMetrics,
                    snapshot: snapshot, block: block, increment: increment, curves: curves,
                    priorSets: SetPosition.priorSets(beforeRow: index, of: exercise)
                )?.mid ?? plan.weight ?? 0
                return sum + Double(plan.reps) * weight
            }
        }
    }
}
