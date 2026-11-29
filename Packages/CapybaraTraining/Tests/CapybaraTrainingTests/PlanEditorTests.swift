import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `PlanEditor` — the pure per-set plan mutations behind `PlanDayScreen`'s "Plan edits" section:
/// stepping reps/RPE/weight/duration, adding a row, removing a row. Every stepping function
/// touches only its own row; the rest of the array must come back byte-identical.
@Suite("PlanEditor")
struct PlanEditorTests {

    private static let rows = [
        SetPlan(reps: 5, rpe: 8, weight: 100, durationSeconds: 30),
        SetPlan(reps: 6, rpe: 7.5, weight: 90, durationSeconds: 20),
        SetPlan(reps: 8, rpe: 6.5, weight: 60, durationSeconds: 10)
    ]

    // MARK: - Reps

    @Test("steps reps by delta, touching only its own row")
    func sr_1ca2e94a_ak_kzp9_repsStepsOwnRowOnly() throws {
        let result = try #require(PlanEditor.steppingReps(in: Self.rows, at: 1, by: 2))
        #expect(result[1].reps == 8)
        #expect(result[0] == Self.rows[0])
        #expect(result[2] == Self.rows[2])
    }

    @Test("reps clamp at the lower bound (1)")
    func sr_1ca2e94a_ak_xk80_repsClampLower() {
        let plans = [SetPlan(reps: 1, rpe: 8)]
        let result = PlanEditor.steppingReps(in: plans, at: 0, by: -5)
        #expect(result?[0].reps == 1)
    }

    @Test("reps clamp at the upper bound (50)")
    func sr_1ca2e94a_ak_xk80_repsClampUpper() {
        let plans = [SetPlan(reps: 49, rpe: 8)]
        let result = PlanEditor.steppingReps(in: plans, at: 0, by: 5)
        #expect(result?[0].reps == 50)
    }

    // MARK: - RPE

    @Test("RPE 0 (unset) steps from a base of 8")
    func sr_1ca2e94a_ak_m3nr_rpeUnsetStepsFromBase() {
        let plans = [SetPlan(reps: 5, rpe: 0)]
        let result = PlanEditor.steppingRPE(in: plans, at: 0, by: 1)
        #expect(result?[0].rpe == 8.5)
    }

    @Test("one delta is one half-step")
    func sr_1ca2e94a_ak_m3nr_rpeDeltaIsHalfStep() {
        let plans = [SetPlan(reps: 5, rpe: 8)]
        let result = PlanEditor.steppingRPE(in: plans, at: 0, by: 1)
        #expect(result?[0].rpe == 8.5)
    }

    @Test("RPE clamps at RPETable.minRPE")
    func sr_1ca2e94a_ak_m3nr_rpeClampsAtMin() {
        let plans = [SetPlan(reps: 5, rpe: RPETable.minRPE)]
        let result = PlanEditor.steppingRPE(in: plans, at: 0, by: -4)
        #expect(result?[0].rpe == RPETable.minRPE)
    }

    @Test("RPE clamps at RPETable.maxRPE")
    func sr_1ca2e94a_ak_m3nr_rpeClampsAtMax() {
        let plans = [SetPlan(reps: 5, rpe: RPETable.maxRPE)]
        let result = PlanEditor.steppingRPE(in: plans, at: 0, by: 4)
        #expect(result?[0].rpe == RPETable.maxRPE)
    }

    // MARK: - Weight

    @Test("nil weight is treated as 0")
    func sr_1ca2e94a_ak_xr66_weightNilTreatedAsZero() {
        let plans = [SetPlan(reps: 5, rpe: 8, weight: nil)]
        let result = PlanEditor.steppingWeight(in: plans, at: 0, by: 1, increment: 2.5)
        #expect(result?[0].weight == 2.5)
    }

    @Test("weight never goes negative")
    func sr_1ca2e94a_ak_xr66_weightNeverNegative() {
        let plans = [SetPlan(reps: 5, rpe: 8, weight: 2)]
        let result = PlanEditor.steppingWeight(in: plans, at: 0, by: -5, increment: 2.5)
        #expect(result?[0].weight == 0)
    }

    @Test("weight honors the passed increment")
    func sr_1ca2e94a_ak_xr66_weightHonorsIncrement() {
        let plans = [SetPlan(reps: 5, rpe: 8, weight: 100)]
        let result = PlanEditor.steppingWeight(in: plans, at: 0, by: 3, increment: 1.25)
        #expect(result?[0].weight == 103.75)
    }

    @Test("an off-grid planned weight snaps onto the new step (issue #510)")
    func sr_1ca2e94a_ak_xr66_weightSnapsToStep() {
        let plans = [SetPlan(reps: 5, rpe: 8, weight: 22.5)]
        #expect(PlanEditor.steppingWeight(in: plans, at: 0, by: 1, increment: 5)?[0].weight == 25)
        #expect(PlanEditor.steppingWeight(in: plans, at: 0, by: -1, increment: 5)?[0].weight == 20)
    }

    // MARK: - Duration

    @Test("nil duration is treated as 0")
    func sr_1ca2e94a_ak_c4gq_durationNilTreatedAsZero() {
        let plans = [SetPlan(reps: 5, rpe: 8, durationSeconds: nil)]
        let result = PlanEditor.steppingDuration(in: plans, at: 0, by: 1)
        #expect(result?[0].durationSeconds == 5)
    }

    @Test("duration steps in 5s increments")
    func sr_1ca2e94a_ak_c4gq_durationSteps5Seconds() {
        let plans = [SetPlan(reps: 5, rpe: 8, durationSeconds: 30)]
        let result = PlanEditor.steppingDuration(in: plans, at: 0, by: 2)
        #expect(result?[0].durationSeconds == 40)
    }

    @Test("duration never goes negative")
    func sr_1ca2e94a_ak_c4gq_durationNeverNegative() {
        let plans = [SetPlan(reps: 5, rpe: 8, durationSeconds: 3)]
        let result = PlanEditor.steppingDuration(in: plans, at: 0, by: -5)
        #expect(result?[0].durationSeconds == 0)
    }

    // MARK: - Add set

    @Test("addingSet copies the last row's values")
    func sr_1ca2e94a_ak_xk82_addingSetCopiesLastRow() {
        let result = PlanEditor.addingSet(to: Self.rows, base: SetPlan(reps: 1, rpe: 1))
        #expect(result.count == Self.rows.count + 1)
        #expect(result.last == Self.rows.last)
    }

    @Test("addingSet falls back to base when plans is empty")
    func sr_1ca2e94a_ak_xk82_addingSetFallsBackToBaseWhenEmpty() {
        let base = SetPlan(reps: 8, rpe: 8)
        let result = PlanEditor.addingSet(to: [], base: base)
        #expect(result == [base])
    }

    // MARK: - Remove set

    @Test("removingSet removes exactly the indexed row")
    func sr_1ca2e94a_ak_xk82_removingSetRemovesIndexedRow() throws {
        let result = try #require(PlanEditor.removingSet(from: Self.rows, at: 1))
        #expect(result.count == 2)
        #expect(result == [Self.rows[0], Self.rows[2]])
    }

    @Test("removingSet returns nil for the last remaining set")
    func sr_1ca2e94a_ak_xk82_removingSetNilForLastRemaining() {
        let plans = [SetPlan(reps: 5, rpe: 8)]
        #expect(PlanEditor.removingSet(from: plans, at: 0) == nil)
    }

    @Test("removingSet returns nil for an out-of-bounds index")
    func sr_1ca2e94a_ak_kzp9_removingSetNilForOutOfBounds() {
        #expect(PlanEditor.removingSet(from: Self.rows, at: 99) == nil)
        #expect(PlanEditor.removingSet(from: Self.rows, at: -1) == nil)
    }

    // MARK: - Out-of-bounds index -> nil for every stepping function

    @Test("every stepping function returns nil for an out-of-bounds index")
    func sr_1ca2e94a_ak_kzp9_steppingFunctionsNilForOutOfBounds() {
        #expect(PlanEditor.steppingReps(in: Self.rows, at: 99, by: 1) == nil)
        #expect(PlanEditor.steppingRPE(in: Self.rows, at: 99, by: 1) == nil)
        #expect(PlanEditor.steppingWeight(in: Self.rows, at: 99, by: 1, increment: 2.5) == nil)
        #expect(PlanEditor.steppingDuration(in: Self.rows, at: 99, by: 1) == nil)
        #expect(PlanEditor.steppingReps(in: Self.rows, at: -1, by: 1) == nil)
    }

    // MARK: - Round-trip through PlannedExercise.updateSetPlans

    @Test("PlanEditor steps that make every row uniform collapse back into the exercise base via updateSetPlans")
    @MainActor
    func sr_1ca2e94a_ak_mr1z_collapsesToBaseThroughUpdateSetPlans() throws {
        let container = try TestSchema.makeContainer()
        let exercise = PlannedExercise()
        exercise.plannedSets = 2
        exercise.plannedReps = 5
        exercise.targetRPE = 8
        container.mainContext.insert(exercise)

        // Diverge one row, then bring it back in line with the other via PlanEditor steps —
        // exercising the same path the view uses (resolvedSetPlans -> PlanEditor -> updateSetPlans).
        var plans = exercise.resolvedSetPlans
        plans[0].reps = 3
        exercise.updateSetPlans(plans)
        #expect(exercise.setPlansData != nil)

        let stepped = try #require(PlanEditor.steppingReps(in: exercise.resolvedSetPlans, at: 0, by: 2))
        #expect(stepped.allSatisfy { $0 == stepped[0] })
        exercise.updateSetPlans(stepped)

        #expect(exercise.setPlansData == nil)
        #expect(exercise.plannedReps == 5)
        #expect(exercise.targetRPE == 8)
        #expect(exercise.resolvedSetPlans == Array(repeating: SetPlan(reps: 5, rpe: 8), count: 2))
    }

    // MARK: - AMRAP (issue #408)

    @Test("toggling AMRAP flips only its own row")
    func sr_cc5b2df0_ak_mdng_togglingAMRAPFlipsOnlyItsRow() throws {
        let result = try #require(PlanEditor.togglingAMRAP(in: Self.rows, at: 1))
        #expect(result[1].isAMRAP)
        #expect(result[1].reps == Self.rows[1].reps)
        #expect(result[0] == Self.rows[0])
        #expect(result[2] == Self.rows[2])
    }

    @Test("toggling AMRAP twice restores the plan")
    func sr_cc5b2df0_ak_mdng_togglingAMRAPTwiceRestores() throws {
        let once = try #require(PlanEditor.togglingAMRAP(in: Self.rows, at: 0))
        let twice = try #require(PlanEditor.togglingAMRAP(in: once, at: 0))
        #expect(twice == Self.rows)
    }

    @Test("toggling AMRAP out of bounds is nil")
    func sr_cc5b2df0_ak_mdng_togglingAMRAPOutOfBoundsIsNil() {
        #expect(PlanEditor.togglingAMRAP(in: Self.rows, at: 3) == nil)
        #expect(PlanEditor.togglingAMRAP(in: Self.rows, at: -1) == nil)
    }

    @Test("stepping reps on an AMRAP row keeps the flag")
    func sr_cc5b2df0_ak_yzb7_steppingRepsOnAMRAPRowKeepsFlag() throws {
        let flagged = try #require(PlanEditor.togglingAMRAP(in: Self.rows, at: 0))
        let stepped = try #require(PlanEditor.steppingReps(in: flagged, at: 0, by: 1))
        #expect(stepped[0].reps == 6)
        #expect(stepped[0].isAMRAP)
    }

    @Test("adding a set copies the last row's AMRAP flag")
    func sr_cc5b2df0_ak_yzb7_addingSetCopiesAMRAPFlag() throws {
        let flagged = try #require(PlanEditor.togglingAMRAP(in: Self.rows, at: 2))
        let added = PlanEditor.addingSet(to: flagged, base: SetPlan(reps: 5, rpe: 8))
        #expect(added.count == 4)
        #expect(added[3].isAMRAP)
    }

    @Test("toggling AMRAP on a uniform plan materializes per-set overrides")
    func sr_cc5b2df0_ak_mdng_toggleOnUniformPlanMaterializesOverrides() throws {
        let container = try TestSchema.makeContainer()
        let exercise = PlannedExercise()
        exercise.plannedSets = 3
        exercise.plannedReps = 5
        exercise.targetRPE = 8
        container.mainContext.insert(exercise)
        #expect(exercise.setPlansData == nil)

        let toggled = try #require(PlanEditor.togglingAMRAP(in: exercise.resolvedSetPlans, at: 2))
        exercise.updateSetPlans(toggled)

        #expect(exercise.setPlansData != nil)
        #expect(exercise.resolvedSetPlans.map(\.isAMRAP) == [false, false, true])
        #expect(exercise.plannedReps == 5)
    }
}
