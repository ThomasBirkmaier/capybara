import Testing
import Foundation
@testable import CapybaraTraining

@Suite("PlanWheelEdit — the plan day's wheel sheet")
struct PlanWheelEditTests {

    private static let exerciseID = UUID()

    private static let uniform = Array(repeating: SetPlan(reps: 8, rpe: 8, weight: 40), count: 3)

    private func values(
        sets: Int = 3, reps: Int = 8, rpe: Double = 8, weight: Double? = 40, duration: Double? = nil
    ) -> PlanWheelEdit.Values {
        PlanWheelEdit.Values(sets: sets, reps: reps, rpe: rpe, weight: weight, durationSeconds: duration)
    }

    private func apply(
        _ values: PlanWheelEdit.Values, to plans: [SetPlan] = uniform,
        scope: PlanWheelEdit.Scope = .allSets, stepKg: Double = 2.5
    ) throws -> PlanWheelEdit.Result {
        try #require(PlanWheelEdit.apply(
            values, to: plans, scope: scope, exerciseID: Self.exerciseID, weightStepKg: stepKg
        ))
    }

    @Test("Unchanged wheels change nothing and record nothing")
    func sr_1ca2e94a_ak_pqrb_unchanged() throws {
        let result = try apply(values())
        #expect(result.plans == Self.uniform)
        #expect(result.changes.isEmpty)
    }

    @Test("All sets: one write per field, recorded as one step on every set")
    func sr_1ca2e94a_ak_pqrb_allSetsFields() throws {
        let result = try apply(values(reps: 6, rpe: 9, weight: 45))
        #expect(result.plans == Array(repeating: SetPlan(reps: 6, rpe: 9, weight: 45), count: 3))
        #expect(result.changes == [
            .stepAll(exerciseID: Self.exerciseID, field: .reps, delta: -2),
            .stepAll(exerciseID: Self.exerciseID, field: .rpe, delta: 2),
            .stepAll(exerciseID: Self.exerciseID, field: .weight, delta: 2)
        ])
    }

    @Test("More sets copy the last row after the edit and record one add per set")
    func sr_1ca2e94a_ak_xk82_addsSets() throws {
        let result = try apply(values(sets: 5, reps: 10))
        #expect(result.plans.count == 5)
        #expect(result.plans.allSatisfy { $0.reps == 10 })
        #expect(result.changes == [
            .stepAll(exerciseID: Self.exerciseID, field: .reps, delta: 2),
            .addSet(exerciseID: Self.exerciseID),
            .addSet(exerciseID: Self.exerciseID)
        ])
    }

    @Test("Fewer sets go from the end, and one always stays")
    func sr_1ca2e94a_ak_xk82_removesSets() throws {
        let two = try apply(values(sets: 1))
        #expect(two.plans.count == 1)
        #expect(two.changes == [
            .removeSet(exerciseID: Self.exerciseID, index: 2),
            .removeSet(exerciseID: Self.exerciseID, index: 1)
        ])
        let none = try apply(values(sets: 0))
        #expect(none.plans.count == 1)
    }

    @Test("A single set edits only its own row and ignores the set count")
    func sr_1ca2e94a_ak_kzp9_singleSet() throws {
        let result = try apply(values(sets: 7, reps: 5), scope: .set(1))
        #expect(result.plans.count == 3)
        #expect(result.plans[1].reps == 5)
        #expect(result.plans[0] == Self.uniform[0])
        #expect(result.plans[2] == Self.uniform[2])
        #expect(result.changes == [.step(exerciseID: Self.exerciseID, field: .reps, index: 1, delta: -3)])
    }

    @Test("A row that isn't there gives nil")
    func sr_1ca2e94a_ak_kzp9_outOfBounds() {
        #expect(PlanWheelEdit.apply(
            values(), to: Self.uniform, scope: .set(3), exerciseID: Self.exerciseID, weightStepKg: 2.5
        ) == nil)
    }

    @Test("An untouched field keeps differing single rows as they are")
    func sr_1ca2e94a_ak_pqrb_untouchedFieldKeepsRows() throws {
        var plans = Self.uniform
        plans[2].weight = 42.5
        let result = try apply(values(rpe: 7), to: plans)
        #expect(result.plans.map(\.weight) == [40, 40, 42.5])
        #expect(result.plans.allSatisfy { $0.rpe == 7 })
    }

    @Test("RPE: unset rows step from the base 8, and the unset row can't be written")
    func sr_1ca2e94a_ak_m3nr_rpeUnset() throws {
        let plans = [SetPlan(reps: 5, rpe: 0)]
        let picked = try apply(values(sets: 1, reps: 5, rpe: 9, weight: nil), to: plans)
        #expect(picked.plans[0].rpe == 9)
        #expect(picked.changes == [.stepAll(exerciseID: Self.exerciseID, field: .rpe, delta: 2)])
        let untouched = try apply(values(sets: 1, reps: 5, rpe: 0, weight: nil), to: plans)
        #expect(untouched.plans == plans)
        #expect(untouched.changes.isEmpty)
    }

    @Test("Weight: an unset weight left at 0 stays unset")
    func sr_1ca2e94a_ak_xr66_weightUnsetStays() throws {
        let plans = [SetPlan(reps: 10, rpe: 8)]
        let result = try apply(values(sets: 1, reps: 10, weight: 0), to: plans)
        #expect(result.plans[0].weight == nil)
        #expect(result.changes.isEmpty)
    }

    @Test("The recorded weight steps replay onto the same value")
    func sr_1ca2e94a_ak_dn06_weightDeltaReplays() {
        for (old, new) in [(40.0, 45.0), (41.25, 45.0), (41.25, 37.5), (0.0, 20.0), (45.0, 0.0)] {
            let delta = PlanWheelEdit.weightDelta(from: old, to: new, stepKg: 2.5)
            #expect(TrainingSessionModel.steppedWeight(from: old, delta: delta, stepKg: 2.5) == new)
        }
    }

    @Test("Hold time: written in seconds, recorded in 5 s steps")
    func sr_1ca2e94a_ak_c4gq_duration() throws {
        let plans = [SetPlan(reps: 0, rpe: 8, durationSeconds: 30)]
        let result = try apply(values(sets: 1, reps: 0, weight: nil, duration: 45), to: plans)
        #expect(result.plans[0].durationSeconds == 45)
        #expect(result.changes == [.stepAll(exerciseID: Self.exerciseID, field: .duration, delta: 3)])
    }

    @Test("An off-grid hold picked onto the grid beside it still counts as one step")
    func sr_1ca2e94a_ak_c4gq_durationOffGrid() throws {
        let plans = [SetPlan(reps: 0, rpe: 8, durationSeconds: 32)]
        let result = try apply(values(sets: 1, reps: 0, weight: nil, duration: 30), to: plans)
        #expect(result.plans[0].durationSeconds == 30)
        #expect(result.changes == [.stepAll(exerciseID: Self.exerciseID, field: .duration, delta: -1)])
    }

    @Test("Without a catalog id the rows change but nothing is offered for later weeks")
    func sr_1ca2e94a_ak_dn06_noExerciseID() throws {
        let result = try #require(PlanWheelEdit.apply(
            values(sets: 4, reps: 6), to: Self.uniform, scope: .allSets, exerciseID: nil, weightStepKg: 2.5
        ))
        #expect(result.plans.count == 4)
        #expect(result.changes.isEmpty)
    }

    @Test("The wheels' rows: sets from 1, planned reps 1…50, hold time on the 5 s grid")
    func sr_1ca2e94a_ak_g3pp_wheelRows() {
        #expect(SetWheelOptions.sets(current: 3) == Array(1...10))
        #expect(SetWheelOptions.sets(current: 9).last == 14)
        #expect(SetWheelOptions.plannedReps(current: 8).first == 1)
        #expect(SetWheelOptions.plannedReps(current: 45).last == 50)
        #expect(SetWheelOptions.plannedReps(current: 0).first == 0)
        let durations = SetWheelOptions.durations(current: 32)
        #expect(durations.contains(32))
        #expect(durations.contains(35))
        #expect(durations.last == 600)
    }

    // MARK: - AMRAP switch (issue #1096)

    private func amrap(_ isOn: Bool, sets: Int = 3) -> PlanWheelEdit.Values {
        PlanWheelEdit.Values(sets: sets, reps: 8, rpe: 8, weight: 40, isAMRAP: isOn)
    }

    @Test("AMRAP on for all sets marks every set and is replayed as that value")
    func sr_cc5b2df0_ak_zmht_allSetsOn() throws {
        let result = try apply(amrap(true))
        #expect(result.plans.map(\.isAMRAP) == [true, true, true])
        #expect(result.plans.map(\.reps) == [8, 8, 8])
        #expect(result.changes == [.setAMRAP(exerciseID: Self.exerciseID, index: nil, isOn: true)])
    }

    @Test("AMRAP on one set marks only that set")
    func sr_cc5b2df0_ak_zmht_singleSetOn() throws {
        let result = try apply(amrap(true), scope: .set(1))
        #expect(result.plans.map(\.isAMRAP) == [false, true, false])
        #expect(result.changes == [.setAMRAP(exerciseID: Self.exerciseID, index: 1, isOn: true)])
    }

    @Test("AMRAP off on a marked set clears only that set")
    func sr_cc5b2df0_ak_zmht_singleSetOff() throws {
        var plans = Self.uniform
        plans[0].isAMRAP = true
        plans[2].isAMRAP = true
        #expect(PlanWheelEdit.amrapStart(of: plans, scope: .set(2)))
        let result = try apply(amrap(false), to: plans, scope: .set(2))
        #expect(result.plans.map(\.isAMRAP) == [true, false, false])
        #expect(result.changes == [.setAMRAP(exerciseID: Self.exerciseID, index: 2, isOn: false)])
    }

    @Test("Mixed sets start off; left off they keep their own marks and nothing is recorded")
    func sr_cc5b2df0_ak_zmht_mixedUntouched() throws {
        var plans = Self.uniform
        plans[1].isAMRAP = true
        #expect(!PlanWheelEdit.amrapStart(of: plans, scope: .allSets))
        let result = try apply(amrap(false), to: plans)
        #expect(result.plans == plans)
        #expect(result.changes.isEmpty)
    }

    @Test("Sets added with the switch on are AMRAP too; no switch leaves the marks alone")
    func sr_cc5b2df0_ak_zmht_addedSetsAndNoSwitch() throws {
        let added = try apply(amrap(true, sets: 4))
        #expect(added.plans.map(\.isAMRAP) == [true, true, true, true])
        #expect(added.changes == [
            .setAMRAP(exerciseID: Self.exerciseID, index: nil, isOn: true),
            .addSet(exerciseID: Self.exerciseID),
        ])
        var plans = Self.uniform
        plans[0].isAMRAP = true
        let untouched = try apply(values(), to: plans)
        #expect(untouched.plans == plans)
        #expect(untouched.changes.isEmpty)
    }

    @Test("The replay sets the value on a later week, whatever that week held")
    func sr_cc5b2df0_ak_zmht_replaySetsTheValue() throws {
        var later = Array(repeating: SetPlan(reps: 6, rpe: 8.5), count: 4)
        later[3].isAMRAP = true
        let allOn = try #require(PlanEditor.settingAMRAP(in: later, at: nil, to: true))
        #expect(allOn.map(\.isAMRAP) == [true, true, true, true])
        #expect(allOn.map(\.reps) == [6, 6, 6, 6])
        let oneOff = try #require(PlanEditor.settingAMRAP(in: later, at: 3, to: false))
        #expect(oneOff.map(\.isAMRAP) == [false, false, false, false])
        #expect(PlanEditor.settingAMRAP(in: later, at: 4, to: true) == nil)
        #expect(PlanEditor.settingAMRAP(in: [], at: nil, to: true) == nil)
    }
}
