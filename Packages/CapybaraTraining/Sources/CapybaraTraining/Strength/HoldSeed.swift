import Foundation

/// The starting hold time of a `.time` exercise (issue #523): the athlete's last performed hold
/// of this exercise, else 30 s. Replaces the former global "Default hold time" setting.
extension Exercise {
    /// The hold an exercise without any performed hold starts from.
    public static let fallbackHoldSeconds: Double = 30

    /// The duration of the most recent performed hold of this exercise (a substitution counts for
    /// the exercise actually performed). Ordered by `completedAt`, else the day's date, then the
    /// set index, so legacy rows without a stamp resolve the same way on every launch. Holds of
    /// `excludingDay` don't count: inside a session, a short first set must not shrink the
    /// target of the sets after it. `nil` without a hold.
    public func lastHoldSeconds(excludingDay day: TrainingDay? = nil) -> Double? {
        let excludedID = day?.id
        let holds = effectiveHistorySlots
            .filter { excludedID == nil || $0.day?.id != excludedID }
            .flatMap { slot in
                slot.performedSets
                    .filter { ($0.durationSeconds ?? 0) > 0 }
                    .map { (date: $0.completedAt ?? slot.day?.date ?? .distantPast, set: $0) }
            }
        return holds
            .max { ($0.date, $0.set.setIndex) < ($1.date, $1.set.setIndex) }?
            .set.durationSeconds
    }

    /// `lastHoldSeconds()`, else `fallbackHoldSeconds` — the seed for a newly planned hold.
    public var holdSeedSeconds: Double { lastHoldSeconds() ?? Self.fallbackHoldSeconds }
}

extension PlannedExercise {
    /// Gives the slot a starting target for `exercise` (issues #310, #337, #523), as adding and
    /// replacing an exercise both do: a hold gets `holdSeedSeconds`, a reps exercise 8 reps, each
    /// only where the slot has no usable value yet, so a value the athlete tuned stays. Review S13:
    /// per-set plans get it too, since they win over the base — Plank 30/45/60 s replaced by Row
    /// left 0 reps on every set, Row 8/8/6 replaced by Plank no hold time.
    public func seedTargets(for exercise: Exercise) {
        if SetTarget.needsHoldSeed(currentDuration: plannedDurationManual, target: exercise.target) {
            plannedDurationManual = exercise.holdSeedSeconds
        }
        if SetTarget.needsRepsSeed(currentReps: plannedReps, target: exercise.target) {
            plannedReps = 8
        }
        let overrides = setPlanOverrides
        guard !overrides.isEmpty else { return }
        let seeded = overrides.map { plan -> SetPlan in
            var plan = plan
            if SetTarget.needsHoldSeed(currentDuration: plan.durationSeconds, target: exercise.target) {
                plan.durationSeconds = plannedDurationManual
            }
            if !plan.isAMRAP, SetTarget.needsRepsSeed(currentReps: plan.reps, target: exercise.target) {
                plan.reps = plannedReps
            }
            return plan
        }
        if seeded != overrides { setPlanOverrides = seeded }
    }
}
