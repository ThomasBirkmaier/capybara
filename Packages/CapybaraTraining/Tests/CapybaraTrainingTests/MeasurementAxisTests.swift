import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `SetTarget`/`SetLoad`: the kind→default mappings and `Exercise.target`/`Exercise.load`/
/// `Exercise.isLoaded`'s fallback/override round-trip through `measurementTargetRaw`/
/// `loadModeRaw`.
@Suite("MeasurementAxis")
@MainActor
struct MeasurementAxisTests {

    @Test("SetTarget.default(for:) maps every kind to its target")
    func sr_5e124499_ak_wv8b_targetDefaultMapping() {
        #expect(SetTarget.default(for: .mainLift) == .reps)
        #expect(SetTarget.default(for: .variation) == .reps)
        #expect(SetTarget.default(for: .accessory) == .reps)
        #expect(SetTarget.default(for: .warmUp) == .reps)
        #expect(SetTarget.default(for: .mobility) == .reps)
        #expect(SetTarget.default(for: .rehab) == .reps)
        #expect(SetTarget.default(for: .stretch) == .time)
    }

    @Test("SetLoad.default(for:) maps every kind to its load")
    func sr_5e124499_ak_wv8b_loadDefaultMapping() {
        #expect(SetLoad.default(for: .mainLift) == .loaded)
        #expect(SetLoad.default(for: .variation) == .loaded)
        #expect(SetLoad.default(for: .accessory) == .loaded)
        #expect(SetLoad.default(for: .warmUp) == .bodyweight)
        #expect(SetLoad.default(for: .mobility) == .bodyweight)
        #expect(SetLoad.default(for: .stretch) == .bodyweight)
        #expect(SetLoad.default(for: .rehab) == .bodyweight)
    }

    @Test("Exercise.target/load/isLoaded fall back to the kind's default when unset")
    func sr_5e124499_ak_wv8b_fallsBackToKindDefault() throws {
        let container = try TestSchema.makeContainer()
        let exercise = Exercise()
        exercise.kind = .stretch
        container.mainContext.insert(exercise)

        #expect(exercise.measurementTargetRaw == nil)
        #expect(exercise.loadModeRaw == nil)
        #expect(exercise.target == .time)
        #expect(exercise.load == .bodyweight)
        #expect(!exercise.isLoaded)
    }

    @Test("An explicit override wins over the kind default and round-trips")
    func sr_5e124499_ak_wv8b_explicitOverrideWins() throws {
        let container = try TestSchema.makeContainer()
        let exercise = Exercise()
        exercise.kind = .accessory // default → .reps target, .loaded load
        container.mainContext.insert(exercise)

        exercise.target = .time
        #expect(exercise.measurementTargetRaw == "time")
        #expect(exercise.target == .time)

        exercise.load = .bodyweight
        #expect(exercise.loadModeRaw == "bodyweight")
        #expect(exercise.load == .bodyweight)
        #expect(!exercise.isLoaded)
    }

    // MARK: - showsRepsColumn (issue #310)

    @Test("showsRepsColumn: loaded reps work shows its own Reps column")
    func sr_5e124499_ak_wcst_showsRepsColumnLoadedReps() {
        #expect(SetTarget.showsRepsColumn(load: .loaded, target: .reps))
    }

    @Test("showsRepsColumn: bodyweight reps work hides it — reps ARE the target column")
    func sr_5e124499_ak_wcst_showsRepsColumnBodyweightReps() {
        #expect(!SetTarget.showsRepsColumn(load: .bodyweight, target: .reps))
    }

    @Test("showsRepsColumn: bodyweight .time work hides it — a plank has no reps concept")
    func sr_5e124499_ak_wcst_showsRepsColumnBodyweightTime() {
        #expect(!SetTarget.showsRepsColumn(load: .bodyweight, target: .time))
    }

    @Test("showsRepsColumn: loaded .time work hides it too (no first-pass catalog content)")
    func sr_5e124499_ak_wcst_showsRepsColumnLoadedTime() {
        #expect(!SetTarget.showsRepsColumn(load: .loaded, target: .time))
    }

    @Test("showsRepsColumn: bodyweight + weight reps work shows its own Reps column (issue #430)")
    func sr_5e124499_ak_wcst_showsRepsColumnBodyweightPlusReps() {
        #expect(SetTarget.showsRepsColumn(load: .bodyweightPlus, target: .reps))
    }

    @Test("showsRepsColumn: bodyweight + weight .time work hides it")
    func sr_5e124499_ak_wcst_showsRepsColumnBodyweightPlusTime() {
        #expect(!SetTarget.showsRepsColumn(load: .bodyweightPlus, target: .time))
    }

    // MARK: - bodyweightPlus (issue #430)

    @Test("SetLoad.bodyweightPlus round-trips its raw value and is never a kind default")
    func sr_5e124499_ak_b99z_bodyweightPlusRawAndDefault() {
        #expect(SetLoad.bodyweightPlus.rawValue == "bodyweightPlus")
        #expect(SetLoad(rawValue: "bodyweightPlus") == .bodyweightPlus)
        #expect(SetLoad.allCases.count == 3)
        for kind in ExerciseKind.allCases {
            #expect(SetLoad.default(for: kind) != .bodyweightPlus)
        }
    }

    @Test("SetLoad.recordsWeight / isAddedWeight")
    func sr_5e124499_ak_b99z_recordsWeightFlags() {
        #expect(SetLoad.loaded.recordsWeight)
        #expect(SetLoad.bodyweightPlus.recordsWeight)
        #expect(!SetLoad.bodyweight.recordsWeight)
        #expect(SetLoad.bodyweightPlus.isAddedWeight)
        #expect(!SetLoad.loaded.isAddedWeight)
        #expect(!SetLoad.bodyweight.isAddedWeight)
    }

    @Test("A bodyweightPlus exercise is not loaded but records weight")
    func sr_5e124499_ak_b99z_bodyweightPlusExercise() throws {
        let container = try TestSchema.makeContainer()
        let exercise = Exercise()
        exercise.kind = .accessory
        container.mainContext.insert(exercise)

        exercise.load = .bodyweightPlus
        #expect(exercise.loadModeRaw == "bodyweightPlus")
        #expect(exercise.load == .bodyweightPlus)
        #expect(!exercise.isLoaded)
        #expect(exercise.recordsWeight)
    }

    // MARK: - needsHoldSeed (issue #310)

    @Test("needsHoldSeed: a .reps exercise never needs a hold seed")
    func sr_5e124499_ak_xbzc_needsHoldSeedRepsNever() {
        #expect(!SetTarget.needsHoldSeed(currentDuration: nil, target: .reps))
        #expect(!SetTarget.needsHoldSeed(currentDuration: 0, target: .reps))
        #expect(!SetTarget.needsHoldSeed(currentDuration: 45, target: .reps))
    }

    @Test("needsHoldSeed: a .time exercise with no usable hold (nil or 0) needs seeding")
    func sr_5e124499_ak_xbzc_needsHoldSeedTimeNoHold() {
        #expect(SetTarget.needsHoldSeed(currentDuration: nil, target: .time))
        #expect(SetTarget.needsHoldSeed(currentDuration: 0, target: .time))
    }

    @Test("needsHoldSeed: a .time exercise with an athlete-tuned hold is left alone")
    func sr_5e124499_ak_xbzc_needsHoldSeedTimeExistingHold() {
        #expect(!SetTarget.needsHoldSeed(currentDuration: 45, target: .time))
    }

    // MARK: - needsRepsSeed (issue #337)

    @Test("needsRepsSeed: a .time exercise never needs a reps seed")
    func sr_5e124499_ak_xbzc_needsRepsSeedTimeNever() {
        #expect(!SetTarget.needsRepsSeed(currentReps: 0, target: .time))
        #expect(!SetTarget.needsRepsSeed(currentReps: 5, target: .time))
    }

    @Test("needsRepsSeed: a .reps exercise with no usable reps (<= 0) needs seeding")
    func sr_5e124499_ak_xbzc_needsRepsSeedRepsNoReps() {
        #expect(SetTarget.needsRepsSeed(currentReps: 0, target: .reps))
        #expect(SetTarget.needsRepsSeed(currentReps: -1, target: .reps))
    }

    @Test("needsRepsSeed: a .reps exercise with an athlete-tuned rep count is left alone")
    func sr_5e124499_ak_xbzc_needsRepsSeedRepsExistingReps() {
        // The whole reason for this predicate (issue #337): a .reps -> .reps substitution must
        // preserve a tuned rep count instead of resetting it to the default 8.
        #expect(!SetTarget.needsRepsSeed(currentReps: 5, target: .reps))
    }

    // MARK: - Replacing across targets (review S13)

    @Test("Replacing a hold with per-set times by a reps exercise, and back, seeds every set")
    func sr_5e124499_ak_xbzc_replaceSeedsPerSetPlans() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let plank = Exercise()
        plank.kind = .accessory
        plank.target = .time
        let row = Exercise()
        row.kind = .accessory
        row.target = .reps
        context.insert(plank)
        context.insert(row)

        // Plank 30/45/60 s → Row: every set gets 8 reps, the hold times stay where they are.
        let hold = PlannedExercise()
        context.insert(hold)
        hold.exercise = plank
        hold.updateSetPlans([30, 45, 60].map { SetPlan(reps: 0, rpe: 7, durationSeconds: $0) })
        hold.exercise = row
        hold.seedTargets(for: row)
        #expect(hold.resolvedSetPlans.map(\.reps) == [8, 8, 8])
        #expect(hold.resolvedSetPlans.map(\.durationSeconds) == [30, 45, 60])

        // Row 8/8/6 → Plank: every set gets the seeded hold; the athlete's reps are kept.
        let sets = PlannedExercise()
        context.insert(sets)
        sets.exercise = row
        sets.updateSetPlans([8, 8, 6].map { SetPlan(reps: $0, rpe: 8) })
        sets.exercise = plank
        sets.seedTargets(for: plank)
        let seeded = Array(repeating: Optional(Exercise.fallbackHoldSeconds), count: 3)
        #expect(sets.resolvedSetPlans.map(\.durationSeconds) == seeded)
        #expect(sets.resolvedSetPlans.map(\.reps) == [8, 8, 6])
    }
}
