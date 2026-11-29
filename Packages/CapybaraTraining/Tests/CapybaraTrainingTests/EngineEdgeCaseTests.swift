import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Boundary and malformed-input behavior of the pure strength engines — cases the happy-path
/// suites don't touch: negative iterations, extreme progression deltas, duplicate/invalid
/// weekdays, zero iterations, non-positive 1RM factors.
@Suite("Engine edge cases")
struct EngineEdgeCaseTests {

    // MARK: - ProgressionGenerator

    private var basePlan: ProgressionGenerator.ExercisePlan {
        ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 8, targetRPE: 8.0,
            plannedWeightManual: 100, isMainLift: false
        )
    }

    @Test("Negative iteration returns the base plan unchanged")
    func sr_091e5274_ak_wwzq_negativeIterationReturnsBase() {
        let result = ProgressionGenerator.plan(
            base: basePlan, type: .moreWeight,
            config: ProgressionConfig(), iteration: -3
        )
        #expect(result.plannedWeightManual == 100)
        #expect(result.targetRPE == 8.0)
    }

    @Test("Extreme RIR delta clamps main-lift RPE to the table bounds")
    func sr_091e5274_ak_wm0g_extremeRIRDeltaClampsRPE() {
        var main = basePlan
        main.isMainLift = true
        var config = ProgressionConfig()
        config.rirDelta = 100   // positive rirDelta lowers the RPE (easier)
        let lowered = ProgressionGenerator.plan(base: main, type: .moreWeight, config: config, iteration: 5)
        #expect(lowered.targetRPE == RPETable.minRPE)

        config.rirDelta = -100  // negative rirDelta raises the RPE (heavier)
        let raised = ProgressionGenerator.plan(base: main, type: .moreWeight, config: config, iteration: 5)
        #expect(raised.targetRPE == RPETable.maxRPE)
    }

    @Test("Extreme negative weight delta clamps accessory weight at 0")
    func sr_091e5274_ak_wm0g_extremeNegativeWeightDeltaClampsAtZero() {
        var config = ProgressionConfig()
        config.weightDeltaAbsolute = -1000
        let result = ProgressionGenerator.plan(base: basePlan, type: .moreWeight, config: config, iteration: 2)
        #expect(result.plannedWeightManual == 0)
    }

    @Test("Negative sets/reps deltas clamp at 0 instead of going negative")
    func sr_091e5274_ak_ffqv_negativeSetAndRepDeltasClampAtZero() {
        var config = ProgressionConfig()
        config.setsDelta = -10
        config.repsDelta = -100
        let fewerSets = ProgressionGenerator.plan(base: basePlan, type: .moreSets, config: config, iteration: 1)
        #expect(fewerSets.plannedSets == 0)
        let fewerReps = ProgressionGenerator.plan(base: basePlan, type: .moreReps, config: config, iteration: 1)
        #expect(fewerReps.plannedReps == 0)
    }

    @Test("dayShift: zero-span pattern shifts a full week; non-positive iterations shift nothing")
    func sr_091e5274_ak_ffqv_dayShiftBounds() {
        #expect(ProgressionGenerator.dayShift(iteration: 1, baseSpanDays: 0) == 7)
        #expect(ProgressionGenerator.dayShift(iteration: 0, baseSpanDays: 6) == 0)
        #expect(ProgressionGenerator.dayShift(iteration: -2, baseSpanDays: 6) == 0)
    }

    // MARK: - BlockPlanner

    @MainActor
    @Test("createBlock deduplicates and drops invalid weekdays for day creation")
    func sr_091e5274_ak_h47f_createBlockNormalizesWeekdays() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)

        // 2 = Monday (duplicated), 0/9 invalid → exactly two days (Mon + Wed).
        let spec = BlockPlanner.NewBlockSpec(
            name: "Edge", startDate: Date(), weekdays: [2, 2, 4, 0, 9], iterations: 3
        )
        let block = BlockPlanner.createBlock(spec, profile: profile, context: context, snapshots: [])
        let days = block.cycles.first?.days ?? []
        #expect(days.count == 2)
    }

    @MainActor
    @Test("createBlock clamps zero/negative iterations to 1")
    func sr_091e5274_ak_h47f_createBlockClampsIterations() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)

        let spec = BlockPlanner.NewBlockSpec(
            name: "Edge", startDate: Date(), weekdays: [], iterations: 0
        )
        let block = BlockPlanner.createBlock(spec, profile: profile, context: context, snapshots: [])
        #expect(block.cycles.first?.iterations == 1)
    }

    // MARK: - OneRepMax factor bounds

    @MainActor
    @Test("Non-positive variation factors never resolve to a derived 1RM")
    func sr_091e5274_ak_h47f_nonPositiveFactorResolvesNil() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let base = Exercise()
        base.kind = .mainLift
        let variation = Exercise()
        variation.oneRMBaseExerciseId = base.id
        context.insert(base)
        context.insert(variation)

        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [base.id: 140]
        context.insert(snapshot)

        variation.oneRMFactor = 0
        #expect(OneRepMax.effective(for: variation, allMetrics: [base, variation], snapshot: snapshot) == nil)
        variation.oneRMFactor = -0.5
        #expect(OneRepMax.effective(for: variation, allMetrics: [base, variation], snapshot: snapshot) == nil)
        // Upper UI bound (1.50) is a plain multiplication — no clamping in the engine.
        variation.oneRMFactor = 1.5
        #expect(OneRepMax.effective(for: variation, allMetrics: [base, variation], snapshot: snapshot) == 210)
    }
}
