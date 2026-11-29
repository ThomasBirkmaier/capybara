import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Per-set plan semantics on PlannedExercise: override resolution, the uniform-collapse
/// normalization of `updateSetPlans`, and progression carrying overrides across iterations.
@Suite("SetPlan")
@MainActor
struct SetPlanTests {

    private func makeExercise() throws -> (ModelContainer, PlannedExercise) {
        let container = try TestSchema.makeContainer()
        let exercise = PlannedExercise()
        exercise.plannedSets = 3
        exercise.plannedReps = 5
        exercise.targetRPE = 8
        container.mainContext.insert(exercise)
        return (container, exercise)
    }

    @Test("Without overrides every row resolves to the exercise-level base")
    func sr_1ca2e94a_ak_mr1z_uniformResolution() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        #expect(exercise.resolvedSetPlans == Array(repeating: SetPlan(reps: 5, rpe: 8), count: 3))
        #expect(exercise.plan(forSet: 0) == SetPlan(reps: 5, rpe: 8))
        // Rows beyond the plan (gym-added sets) fall back to the base too.
        #expect(exercise.plan(forSet: 7) == SetPlan(reps: 5, rpe: 8))
    }

    @Test("Overrides resolve per row; missing tail rows pad with the base")
    func sr_1ca2e94a_ak_mr1z_overrideResolution() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        exercise.setPlanOverrides = [SetPlan(reps: 3, rpe: 9)]
        #expect(exercise.resolvedSetPlans == [
            SetPlan(reps: 3, rpe: 9), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)
        ])
        #expect(exercise.plan(forSet: 0).reps == 3)
        #expect(exercise.plan(forSet: 1).reps == 5)
    }

    @Test("updateSetPlans stores varied rows and adjusts plannedSets")
    func sr_1ca2e94a_ak_mr1z_updateStoresVariedPlans() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        var plans = exercise.resolvedSetPlans
        plans[2].rpe = 9.5
        plans.append(SetPlan(reps: 8, rpe: 7))
        exercise.updateSetPlans(plans)

        #expect(exercise.plannedSets == 4)
        #expect(exercise.setPlanOverrides == plans)
        // The base stays untouched while the plan varies.
        #expect(exercise.plannedReps == 5)
        #expect(exercise.targetRPE == 8)
    }

    @Test("updateSetPlans collapses a uniform list back into the exercise-level base")
    func sr_1ca2e94a_ak_mr1z_updateCollapsesUniformPlans() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        exercise.setPlanOverrides = [
            SetPlan(reps: 3, rpe: 9), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)
        ]
        exercise.updateSetPlans(Array(repeating: SetPlan(reps: 6, rpe: 7.5), count: 2))

        #expect(exercise.setPlansData == nil)
        #expect(exercise.plannedSets == 2)
        #expect(exercise.plannedReps == 6)
        #expect(exercise.targetRPE == 7.5)
        #expect(exercise.resolvedSetPlans == Array(repeating: SetPlan(reps: 6, rpe: 7.5), count: 2))
    }

    @Test("Progression shifts per-set overrides by the same delta as the base")
    func sr_ee22e293_ak_b4m8_progressionShiftsOverrides() {
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 5, targetRPE: 8, plannedWeightManual: nil,
            isMainLift: true,
            setPlans: [SetPlan(reps: 3, rpe: 9), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)]
        )

        var config = ProgressionConfig()
        config.repsDelta = 1
        let moreReps = ProgressionGenerator.plan(
            base: base, type: .moreReps, config: config, iteration: 2
        )
        #expect(moreReps.plannedReps == 7)
        #expect(moreReps.setPlans.map(\.reps) == [5, 7, 7])

        var rirConfig = ProgressionConfig()
        rirConfig.rirDelta = 0.5
        let moreWeight = ProgressionGenerator.plan(
            base: base, type: .moreWeight, config: rirConfig, iteration: 1
        )
        #expect(moreWeight.targetRPE == 7.5)
        #expect(moreWeight.setPlans.map(\.rpe) == [8.5, 7.5, 7.5])
    }

    @Test(".moreWeight leaves weights/RPE unchanged for a non-loaded exercise")
    func sr_ee22e293_ak_fbxz_moreWeightSkipsNonLoadedExercise() {
        let loadedBase = ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 5, targetRPE: 8, plannedWeightManual: 20,
            isMainLift: false, isLoaded: false,
            setPlans: [SetPlan(reps: 5, rpe: 8, weight: 20)]
        )
        var config = ProgressionConfig()
        config.rirDelta = 0.5
        config.weightDeltaAbsolute = 2.5
        let result = ProgressionGenerator.plan(
            base: loadedBase, type: .moreWeight, config: config, iteration: 3
        )
        #expect(result.targetRPE == loadedBase.targetRPE)
        #expect(result.plannedWeightManual == loadedBase.plannedWeightManual)
        #expect(result.setPlans == loadedBase.setPlans)
    }

    @Test("durationSeconds round-trips through setPlansData JSON")
    func sr_cc5b2df0_ak_mn9d_durationRoundTrips() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        exercise.setPlanOverrides = [SetPlan(reps: 3, rpe: 9, durationSeconds: 45)]
        #expect(exercise.setPlanOverrides == [SetPlan(reps: 3, rpe: 9, durationSeconds: 45)])
        #expect(exercise.plan(forSet: 0).durationSeconds == 45)
    }

    @Test("Old JSON without the durationSeconds key decodes as nil")
    func sr_cc5b2df0_ak_mn9d_oldJSONDecodesDurationAsNil() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        // Pre-duration shape: no "durationSeconds" key at all.
        let legacyJSON = #"[{"reps":3,"rpe":9}]"#
        exercise.setPlansData = Data(legacyJSON.utf8)
        let decoded = exercise.setPlanOverrides
        #expect(decoded == [SetPlan(reps: 3, rpe: 9)])
        #expect(decoded.first?.durationSeconds == nil)
    }

    @Test("addCycle copies per-set overrides onto the progressed exercise")
    func sr_ee22e293_ak_b4m8_addCycleCarriesOverrides() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)

        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Block", startDate: Date(), weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: []
        )
        let day = try #require(block.sortedCycles.first?.sortedDays.first)
        let exercise = PlannedExercise()
        exercise.plannedSets = 3; exercise.plannedReps = 5; exercise.targetRPE = 8
        exercise.setPlanOverrides = [
            SetPlan(reps: 3, rpe: 9), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)
        ]
        exercise.day = day; day.exercises.append(exercise); context.insert(exercise)
        context.saveChanges()

        let newCycle = try #require(BlockPlanner.addCycle(to: block, context: context))
        let copied = try #require(newCycle.sortedDays.first?.sortedExercises.first)
        #expect(copied.setPlanOverrides == exercise.setPlanOverrides)
    }

    // MARK: - AMRAP (issue #408)

    @Test("A new SetPlan is not AMRAP")
    func sr_cc5b2df0_ak_b83d_amrapDefaultsFalse() {
        #expect(SetPlan(reps: 5, rpe: 8).isAMRAP == false)
    }

    @Test("isAMRAP round-trips through setPlansData JSON")
    func sr_cc5b2df0_ak_mn9d_amrapRoundTripsThroughJSON() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        let plans = [SetPlan(reps: 5, rpe: 8, isAMRAP: true), SetPlan(reps: 5, rpe: 8)]
        exercise.setPlanOverrides = plans
        #expect(exercise.setPlanOverrides == plans)
        #expect(exercise.plan(forSet: 0).isAMRAP)
        #expect(exercise.plan(forSet: 1).isAMRAP == false)
    }

    @Test("Legacy JSON without the isAMRAP key decodes every row as false")
    func sr_cc5b2df0_ak_mn9d_legacyJSONWithoutAMRAPKeyDecodesAllRows() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        let legacyJSON = #"[{"reps":3,"rpe":9,"weight":60},{"reps":5,"rpe":8,"durationSeconds":30}]"#
        exercise.setPlansData = Data(legacyJSON.utf8)
        let decoded = exercise.setPlanOverrides
        #expect(decoded.count == 2)
        #expect(decoded.allSatisfy { !$0.isAMRAP })
        #expect(decoded[0].weight == 60)
        #expect(decoded[1].durationSeconds == 30)
    }

    @Test("updateSetPlans keeps a uniform all-AMRAP list as overrides")
    func sr_cc5b2df0_ak_b83d_updateSetPlansKeepsUniformAMRAPList() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        let plans = Array(repeating: SetPlan(reps: 5, rpe: 8, isAMRAP: true), count: 3)
        exercise.updateSetPlans(plans)
        #expect(exercise.setPlansData != nil)
        #expect(exercise.setPlanOverrides == plans)
        #expect(exercise.resolvedSetPlans == plans)
        // The exercise-level base itself is never AMRAP.
        #expect(exercise.baseSetPlan.isAMRAP == false)
    }

    @Test("updateSetPlans collapses again once the AMRAP flags are cleared")
    func sr_cc5b2df0_ak_b83d_updateSetPlansCollapsesOnceAMRAPCleared() throws {
        let (container, exercise) = try makeExercise()
        _ = container
        exercise.updateSetPlans(Array(repeating: SetPlan(reps: 5, rpe: 8, isAMRAP: true), count: 3))
        let cleared = exercise.resolvedSetPlans.map { plan -> SetPlan in
            var plan = plan
            plan.isAMRAP = false
            return plan
        }
        exercise.updateSetPlans(cleared)
        #expect(exercise.setPlansData == nil)
        #expect(exercise.resolvedSetPlans == Array(repeating: SetPlan(reps: 5, rpe: 8), count: 3))
    }

    @Test("isAMRAP(for:) only holds for a reps target")
    func sr_cc5b2df0_ak_ryz6_isAMRAPForTargetGatesTime() {
        let plan = SetPlan(reps: 5, rpe: 8, isAMRAP: true)
        #expect(plan.isAMRAP(for: .reps))
        #expect(plan.isAMRAP(for: .time) == false)
        #expect(SetPlan(reps: 5, rpe: 8).isAMRAP(for: .reps) == false)
    }

    @Test("amrapBaseLabel reads \"reps+\" and is nil without a base")
    func sr_cc5b2df0_ak_ryz6_amrapBaseLabel() {
        #expect(SetPlan(reps: 5, rpe: 8, isAMRAP: true).amrapBaseLabel == "5+")
        #expect(SetPlan(reps: 0, rpe: 8, isAMRAP: true).amrapBaseLabel == nil)
    }

    @Test(".moreReps shifts an AMRAP row's base reps and keeps the flag")
    func sr_ee22e293_ak_p6h7_progressionMoreRepsShiftsAMRAPBaseKeepsFlag() {
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 2, plannedReps: 5, targetRPE: 8, plannedWeightManual: nil,
            isMainLift: true,
            setPlans: [SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8, isAMRAP: true)]
        )
        var config = ProgressionConfig()
        config.repsDelta = 1
        let result = ProgressionGenerator.plan(base: base, type: .moreReps, config: config, iteration: 2)
        #expect(result.setPlans.map(\.reps) == [7, 7])
        #expect(result.setPlans.map(\.isAMRAP) == [false, true])
    }

    @Test("addCycle carries the AMRAP flags onto the progressed exercise")
    func sr_ee22e293_ak_p6h7_addCycleCarriesAMRAPFlags() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)

        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Block", startDate: Date(), weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: []
        )
        let day = try #require(block.sortedCycles.first?.sortedDays.first)
        let exercise = PlannedExercise()
        exercise.plannedSets = 2; exercise.plannedReps = 5; exercise.targetRPE = 8
        exercise.setPlanOverrides = [SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8, isAMRAP: true)]
        exercise.day = day; day.exercises.append(exercise); context.insert(exercise)
        context.saveChanges()

        let newCycle = try #require(BlockPlanner.addCycle(to: block, context: context))
        let copied = try #require(newCycle.sortedDays.first?.sortedExercises.first)
        #expect(copied.setPlanOverrides.map(\.isAMRAP) == [false, true])
    }

    @Test(".moreWeight grows a bodyweight + weight exercise's added weight by the absolute step (issue #430)")
    func sr_ee22e293_ak_r0wh_moreWeightShiftsAddedWeight() {
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 8, targetRPE: 8, plannedWeightManual: 10,
            isMainLift: false, isLoaded: false, isAddedWeight: true,
            setPlans: [SetPlan(reps: 8, rpe: 8, weight: 10), SetPlan(reps: 6, rpe: 8, weight: 12.5)]
        )
        var config = ProgressionConfig()
        config.weightDeltaAbsolute = 2.5
        let result = ProgressionGenerator.plan(base: base, type: .moreWeight, config: config, iteration: 2)
        #expect(result.plannedWeightManual == 15)
        #expect(result.setPlans.map(\.weight) == [15, 17.5])
        #expect(result.targetRPE == base.targetRPE)
    }

    @Test(".moreWeight keeps an unset added weight nil — bodyweight only stays bodyweight only")
    func sr_ee22e293_ak_r0wh_moreWeightKeepsNilAddedWeight() {
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 8, targetRPE: 8, plannedWeightManual: nil,
            isMainLift: false, isLoaded: false, isAddedWeight: true,
            setPlans: [SetPlan(reps: 8, rpe: 8)]
        )
        var config = ProgressionConfig()
        config.weightDeltaAbsolute = 2.5
        let result = ProgressionGenerator.plan(base: base, type: .moreWeight, config: config, iteration: 2)
        #expect(result.plannedWeightManual == nil)
        #expect(result.setPlans.map(\.weight) == [nil])
    }

    @Test(".moreWeight keeps an added weight of 0 at 0 — it reads BW exactly like an unset one")
    func sr_ee22e293_ak_r0wh_moreWeightKeepsZeroAddedWeight() {
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 2, plannedReps: 8, targetRPE: 8, plannedWeightManual: 0,
            isMainLift: false, isLoaded: false, isAddedWeight: true,
            setPlans: [SetPlan(reps: 8, rpe: 8, weight: 0), SetPlan(reps: 8, rpe: 8, weight: 5)]
        )
        var config = ProgressionConfig()
        config.weightDeltaAbsolute = 2.5
        let result = ProgressionGenerator.plan(base: base, type: .moreWeight, config: config, iteration: 1)
        #expect(result.plannedWeightManual == 0)
        #expect(result.setPlans.map(\.weight) == [0, 7.5])
    }

    @Test(".moreWeight on a main-lift bodyweight + weight exercise adds weight, not an RPE shift")
    func sr_ee22e293_ak_r0wh_moreWeightMainLiftAddedWeightDoesNotShiftRPE() {
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 5, targetRPE: 8, plannedWeightManual: 20,
            isMainLift: true, isLoaded: false, isAddedWeight: true
        )
        var config = ProgressionConfig()
        config.rirDelta = 0.5
        config.weightDeltaAbsolute = 2.5
        let result = ProgressionGenerator.plan(base: base, type: .moreWeight, config: config, iteration: 1)
        #expect(result.targetRPE == 8)
        #expect(result.plannedWeightManual == 22.5)
    }
}
