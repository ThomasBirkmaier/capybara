import CapybaraTraining
import Foundation

/// Issue #862: what a block plan's weeks add up to before it is saved: per week the planned hard
/// sets per muscle and the planned systemic load, counted as `weekly_series`' muscle table counts
/// them (a hard set has an RPE of at least 7), with the values the plan itself gives its new
/// exercises and its `exerciseAdjustments`.
extension ExchangeData {

    /// One exercise as the plan's weeks count it.
    struct PlanMuscleProfile {
        var credits: [MuscleGroup: Double]
        var systemicLoad: Double
    }

    /// One object per plan week, in plan order: `week` (named as the import names the cycle),
    /// `systemicLoad` (two decimals) and `hardSets` (muscle slug → credit, muscles without a hard
    /// set left out).
    func planMuscleWeeks(_ plan: InterchangePlan) -> JSONValue {
        let profiles = planMuscleProfiles(plan)
        return .array(plan.weeks.enumerated().map { index, week in
            var credits: [MuscleGroup: Double] = [:]
            var load = 0.0
            for day in week.days where !day.isRide {
                for slot in day.exercises ?? [] {
                    guard let profile = Self.profileKey(slot).flatMap({ profiles[$0] }) else { continue }
                    for set in slot.sets where set.rpe >= TonnageDistribution.hardSetMinimumRPE {
                        for (muscle, credit) in profile.credits {
                            credits[muscle, default: 0] += credit
                        }
                        load += SystemicLoad.setLoad(systemicLoad: profile.systemicLoad, rpe: set.rpe)
                    }
                }
            }
            return .object([
                "week": .string(InterchangePlanValidator.weekName(week, index: index)),
                "systemicLoad": .decimal((load * 100).rounded() / 100),
                "hardSets": ExchangeQueries.creditObject(credits)
            ])
        })
    }

    /// The key a slot's exercise has in `planMuscleProfiles`: its id, or `new:` and its key.
    private static func profileKey(_ slot: InterchangePlan.Slot) -> String? {
        if let id = slot.exerciseId { return id.uuidString }
        return slot.newExerciseKey.map { "new:" + $0 }
    }

    /// Every library exercise with the plan's adjustments applied, and the plan's new exercises.
    private func planMuscleProfiles(_ plan: InterchangePlan) -> [String: PlanMuscleProfile] {
        let adjustments = Dictionary(
            (plan.exerciseAdjustments ?? []).map { ($0.exerciseId, $0) }, uniquingKeysWith: { first, _ in first }
        )
        var profiles: [String: PlanMuscleProfile] = [:]
        for exercise in exercises {
            let adjustment = adjustments[exercise.id]
            let load = adjustment?.systemicLoad ?? inheritedAdjustedLoad(exercise, adjustments: adjustments)
                ?? exercise.systemicLoad ?? exercise.kind.flatMap(Strain.defaultFactor(for:)) ?? 0
            profiles[exercise.id.uuidString] = PlanMuscleProfile(
                credits: Self.setCredits(
                    shares: adjustment?.muscleShares ?? exercise.muscleShares, catalogKey: exercise.catalogKey
                ),
                systemicLoad: load
            )
        }
        let declared = plan.newExercises ?? []
        let newByKey = Dictionary(declared.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for definition in declared {
            profiles["new:" + definition.key] = PlanMuscleProfile(
                credits: Self.setCredits(shares: definition.muscleShares ?? [:], catalogKey: nil),
                systemicLoad: newSystemicLoad(definition, newByKey: newByKey, adjustments: adjustments)
            )
        }
        return profiles
    }

    /// A new exercise's systemic load as the app resolves it after the import: its own, else for
    /// a variation its base's (the base's own where the plan declares it, the library's resolved
    /// value otherwise), else the kind default.
    private func newSystemicLoad(
        _ definition: InterchangePlan.NewExercise, newByKey: [String: InterchangePlan.NewExercise],
        adjustments: [UUID: InterchangePlan.ExerciseAdjustment]
    ) -> Double {
        guard Strain.bearsStrain(definition.kind) else { return 0 }
        if let own = definition.systemicLoad { return own }
        if definition.kind == .variation {
            // Spelled out rather than `adjusted ?? exercise(id:).flatMap(Self.ownSystemicLoad)`: the
            // right side of `??` is a nonisolated autoclosure, and the Swift of the public mirror's
            // CodeQL runner rejects the main-actor method reference there.
            if let id = definition.oneRepMaxBaseExerciseId {
                if let adjusted = adjustments[id]?.systemicLoad { return adjusted }
                if let base = exercise(id: id), let own = Self.ownSystemicLoad(base) { return own }
            }
            if let key = definition.oneRepMaxBaseNewExerciseKey, let base = newByKey[key]?.systemicLoad {
                return base
            }
        }
        return Strain.defaultFactor(for: definition.kind) ?? 0
    }

    /// The export gives only the resolved load, so whether a value is the exercise's own is
    /// guessed: a built-in always has its own (the catalog rates every lifting entry), the
    /// athlete's own exercise has one unless it equals the kind default.
    private static func ownSystemicLoad(_ exercise: Exercise) -> Double? {
        guard let load = exercise.systemicLoad else { return nil }
        if exercise.catalogKey != nil { return load }
        return exercise.kind.flatMap(Strain.defaultFactor(for:)) == load ? nil : load
    }

    /// The plan's new load for a library variation that inherits its base's (the athlete's own
    /// variation whose resolved load equals the base's) when the plan adjusts that base; else nil.
    private func inheritedAdjustedLoad(
        _ exercise: Exercise, adjustments: [UUID: InterchangePlan.ExerciseAdjustment]
    ) -> Double? {
        guard exercise.kind == .variation, exercise.catalogKey == nil, let baseID = exercise.baseExerciseId,
              let adjusted = adjustments[baseID]?.systemicLoad,
              let base = self.exercise(id: baseID), base.systemicLoad == exercise.systemicLoad
        else { return nil }
        return adjusted
    }
}
