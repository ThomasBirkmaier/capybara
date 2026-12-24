import Foundation

/// Pure per-set plan mutations for the day planner (`PlanDayScreen`): stepping a row's
/// reps/RPE/weight/duration, adding a row, removing a row. Every function takes the full
/// `[SetPlan]` and returns the full array (or nil when the edit doesn't apply) — a step only
/// ever touches its own row, the rest come back byte-identical. No SwiftData, no
/// `ModelContext`: the caller is responsible for persisting the result, typically via
/// `PlannedExercise.updateSetPlans(_:)` + `modelContext.saveChanges()`.
nonisolated public enum PlanEditor {

    /// Valid reps range for a set row.
    public static let repsRange: ClosedRange<Int> = 1...50
    /// RPE step size for one `stepRPE` delta.
    public static let rpeStep = 0.5
    /// Manual hold-time step size (seconds) for one `stepDuration` delta.
    public static let durationStepSeconds = 5.0

    /// Steps `plans[index].reps` by `delta`, clamped to `repsRange`. `nil` when `index` is out
    /// of bounds — the caller skips persisting.
    public static func steppingReps(in plans: [SetPlan], at index: Int, by delta: Int) -> [SetPlan]? {
        guard plans.indices.contains(index) else { return nil }
        var plans = plans
        plans[index].reps = min(max(plans[index].reps + delta, repsRange.lowerBound), repsRange.upperBound)
        return plans
    }

    /// Steps `plans[index].rpe` by `delta` half-steps. RPE 0 (unset) steps from a base of 8, then
    /// clamps to `RPETable.minRPE...maxRPE`. `nil` when `index` is out of bounds.
    public static func steppingRPE(in plans: [SetPlan], at index: Int, by delta: Int) -> [SetPlan]? {
        guard plans.indices.contains(index) else { return nil }
        var plans = plans
        let base = plans[index].rpe == 0 ? 8 : plans[index].rpe
        plans[index].rpe = min(max(base + Double(delta) * rpeStep, RPETable.minRPE), RPETable.maxRPE)
        return plans
    }

    /// Steps `plans[index].weight` (manual plan weight, `nil` treated as 0) by `delta` steps of
    /// `increment` along the plate grid, clamped to >= 0 — the same grid snapping as the log
    /// sheet (`TrainingSessionModel.steppedWeight`), so a weight planned on an old step lands on
    /// the exercise's new one (issue #510). `nil` when `index` is out of bounds.
    public static func steppingWeight(
        in plans: [SetPlan], at index: Int, by delta: Int, increment: Double
    ) -> [SetPlan]? {
        guard plans.indices.contains(index) else { return nil }
        var plans = plans
        plans[index].weight = TrainingSessionModel.steppedWeight(
            from: plans[index].weight ?? 0, delta: delta, stepKg: increment
        )
        return plans
    }

    /// Steps `plans[index].durationSeconds` (manual hold-time target, `nil` treated as 0) by
    /// `delta * durationStepSeconds`, clamped to >= 0. `nil` when `index` is out of bounds.
    public static func steppingDuration(in plans: [SetPlan], at index: Int, by delta: Int) -> [SetPlan]? {
        guard plans.indices.contains(index) else { return nil }
        var plans = plans
        plans[index].durationSeconds = max(0, (plans[index].durationSeconds ?? 0) + Double(delta) * durationStepSeconds)
        return plans
    }

    /// Flips `plans[index].isAMRAP` (issue #408); every other row and field is untouched. `nil`
    /// when `index` is out of bounds.
    public static func togglingAMRAP(in plans: [SetPlan], at index: Int) -> [SetPlan]? {
        guard plans.indices.contains(index) else { return nil }
        var plans = plans
        plans[index].isAMRAP.toggle()
        return plans
    }

    /// Sets the AMRAP flag of `plans[index]`, or of every row for a `nil` index (the wheel
    /// sheet's switch, issue #1096); every other field is untouched. `nil` when `index` is out of
    /// bounds or there are no rows.
    public static func settingAMRAP(in plans: [SetPlan], at index: Int?, to isOn: Bool) -> [SetPlan]? {
        let rows: Range<Int>
        if let index {
            guard plans.indices.contains(index) else { return nil }
            rows = index..<(index + 1)
        } else {
            guard !plans.isEmpty else { return nil }
            rows = plans.indices
        }
        var plans = plans
        for row in rows { plans[row].isAMRAP = isOn }
        return plans
    }

    /// "+ Set": appends a copy of the last row's targets (including its AMRAP flag); `base` when
    /// `plans` is empty.
    public static func addingSet(to plans: [SetPlan], base: SetPlan) -> [SetPlan] {
        var plans = plans
        plans.append(plans.last ?? base)
        return plans
    }

    /// Removes exactly `plans[index]`. `nil` when the row can't be dropped — the last remaining
    /// set (an exercise always keeps >= 1 set), or an out-of-bounds `index`.
    public static func removingSet(from plans: [SetPlan], at index: Int) -> [SetPlan]? {
        guard plans.count > 1, plans.indices.contains(index) else { return nil }
        var plans = plans
        plans.remove(at: index)
        return plans
    }
}
