import Foundation

/// Pure progression maths used when a cycle is materialized into concrete training days.
///
/// `nonisolated enum` (like `WeightSuggestion` / `PhysiologyResolver`) so it is directly unit-testable.
/// The view layer owns the SwiftData model creation; this type only computes the progressed
/// targets per iteration and the per-iteration date shift.
nonisolated enum ProgressionGenerator {

    /// The planned targets of one exercise, as plain values. `setPlans` carries the per-set
    /// overrides (empty for uniform plans); progression shifts them by the same delta as the
    /// base so a top-set/backoff structure keeps its shape across iterations.
    struct ExercisePlan: Equatable, Sendable {
        var plannedSets: Int
        var plannedReps: Int
        var targetRPE: Double
        var plannedWeightManual: Double?
        var isMainLift: Bool
        /// False for a non-loaded exercise (see `SetLoad`) — `.moreWeight`
        /// progression never touches its (nonexistent) weight target.
        var isLoaded: Bool
        /// True for a bodyweight + weight exercise (issue #430): `.moreWeight` grows its optional
        /// added weight by the absolute step, never a 1RM-derived RPE shift, even for a main lift.
        var isAddedWeight: Bool
        var setPlans: [SetPlan]

        init(plannedSets: Int, plannedReps: Int, targetRPE: Double,
             plannedWeightManual: Double?, isMainLift: Bool, isLoaded: Bool = true,
             isAddedWeight: Bool = false, setPlans: [SetPlan] = []) {
            self.plannedSets = plannedSets
            self.plannedReps = plannedReps
            self.targetRPE = targetRPE
            self.plannedWeightManual = plannedWeightManual
            self.isMainLift = isMainLift
            self.isLoaded = isLoaded
            self.isAddedWeight = isAddedWeight
            self.setPlans = setPlans
        }
    }

    /// Returns the exercise's targets for a given 0-based iteration. Iteration 0 returns the base
    /// unchanged. Targets are clamped to sensible bounds.
    static func plan(
        base: ExercisePlan,
        type: ProgressionType,
        config: ProgressionConfig,
        iteration: Int
    ) -> ExercisePlan {
        guard iteration > 0 else { return base }
        var result = base
        let steps = Double(iteration)

        switch type {
        case .none:
            break
        case .moreWeight:
            guard base.isLoaded || base.isAddedWeight else { break }
            if base.isMainLift && !base.isAddedWeight {
                // A row without an RPE (0) stays without one: clamping would turn it into RPE 6.
                func shifted(_ rpe: Double) -> Double {
                    guard rpe > 0 else { return rpe }
                    return min(max(rpe - config.rirDelta * steps, RPETable.minRPE), RPETable.maxRPE)
                }
                result.targetRPE = shifted(base.targetRPE)
                result.setPlans = base.setPlans.map { plan in
                    var row = plan
                    row.rpe = shifted(plan.rpe)
                    return row
                }
            } else {
                // An added weight of 0 reads "BW" exactly like an unset one, so it must not grow
                // either — otherwise two identical-looking BW rows diverge after one cycle.
                let grows: (Double) -> Bool = { !base.isAddedWeight || $0 > 0 }
                if let weight = base.plannedWeightManual, grows(weight) {
                    result.plannedWeightManual = max(0, weight + config.weightDeltaAbsolute * steps)
                }
                result.setPlans = base.setPlans.map { plan in
                    var shifted = plan
                    if let weight = plan.weight, grows(weight) {
                        shifted.weight = max(0, weight + config.weightDeltaAbsolute * steps)
                    }
                    return shifted
                }
            }
        case .moreSets:
            // Overrides stay as-is; the added rows resolve to the exercise-level base.
            result.plannedSets = max(0, base.plannedSets + config.setsDelta * iteration)
        case .moreReps:
            // Issue #408: an AMRAP row's `reps` is its base/minimum and shifts like any other; the
            // copied `SetPlan` keeps its `isAMRAP` flag.
            result.plannedReps = max(0, base.plannedReps + config.repsDelta * iteration)
            result.setPlans = base.setPlans.map { plan in
                var shifted = plan
                shifted.reps = max(0, plan.reps + config.repsDelta * iteration)
                return shifted
            }
        }
        return result
    }

    /// Day shift (in days) for iteration `iteration`, given the span of the base day-pattern.
    /// `baseSpanDays` is the number of days between the earliest and latest base day (0 for a
    /// single-day pattern). Each iteration shifts by a whole number of weeks covering the span, so
    /// a one-week microcycle repeats every 7 days and a two-week one every 14. Dates remain freely
    /// editable afterwards.
    static func dayShift(iteration: Int, baseSpanDays: Int) -> Int {
        guard iteration > 0 else { return 0 }
        let weeks = baseSpanDays / 7 + 1
        return iteration * weeks * 7
    }
}
