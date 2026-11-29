import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

// MARK: - Fixtures

/// Detached `PlannedExercise`/`LoggedSet` graphs — no `ModelContainer` needed since
/// `TrainingSessionModel` only reads plan/log values through plain properties. Both sides of the
/// relationship are wired by hand, mirroring `SessionSuggestionsTests.logSet`.
@MainActor
private enum Fixtures {
    /// A `PlannedExercise` with the given exercise-level plan. `sets` only stamps `plannedSets`
    /// (metadata); callers add the matching `LoggedSet` rows themselves via `addSet`.
    static func exercise(
        sets: Int, reps: Int = 5, rpe: Double = 8, weight: Double? = nil, duration: Double? = nil
    ) -> PlannedExercise {
        let exercise = PlannedExercise()
        exercise.plannedSets = sets
        exercise.plannedReps = reps
        exercise.targetRPE = rpe
        exercise.plannedWeightManual = weight
        exercise.plannedDurationManual = duration
        return exercise
    }

    @discardableResult
    static func addSet(
        to exercise: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        completedAt: Date? = nil, durationSeconds: Double? = nil
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.completedAt = completedAt
        set.durationSeconds = durationSeconds
        set.exercise = exercise
        exercise.loggedSets.append(set)
        return set
    }
}

// MARK: - Lazy defaults

/// `pendingValues(for:exercise:suggestion:)` on an untouched set (nothing in `pending` yet) —
/// the lazy seeding read through the row's set plan.
@Suite("TrainingSessionModel.pendingValues — lazy defaults")
@MainActor
struct TrainingSessionModelDefaultsTests {

    @Test("Weight defaults to the row's plan target when one is set")
    func sr_255d032c_ak_szr5_weightDefaultsToPlanTarget() {
        let exercise = Fixtures.exercise(sets: 1, weight: 81)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.weight == 81)
    }

    @Test("Weight falls back to the suggestion's midpoint when the row has no target")
    func sr_255d032c_ak_szr5_weightFallsBackToSuggestionMid() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        let suggestion = WeightSuggestion.Range(min: 78, mid: 81, max: 84)

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: suggestion)
        #expect(values.weight == 81)
    }

    @Test("Reps default to the logged row's own reps when already set")
    func sr_255d032c_ak_v1fz_repsDefaultToRowReps() {
        let exercise = Fixtures.exercise(sets: 1, reps: 5)
        let set = Fixtures.addSet(to: exercise, index: 0, reps: 7)
        let model = TrainingSessionModel()

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.reps == 7)
    }

    @Test("Reps fall back to the plan when the row has none yet")
    func sr_255d032c_ak_v1fz_repsFallBackToPlan() {
        let exercise = Fixtures.exercise(sets: 1, reps: 5)
        let set = Fixtures.addSet(to: exercise, index: 0, reps: 0)
        let model = TrainingSessionModel()

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.reps == 5)
    }

    @Test("RPE within the table range passes through unclamped")
    func sr_255d032c_ak_b4t2_rpeWithinRange() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 8)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        #expect(model.pendingValues(for: set, exercise: exercise, suggestion: nil).rpe == 8)
    }

    @Test("RPE below the table minimum clamps to 6")
    func sr_255d032c_ak_b4t2_rpeClampsLow() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 3)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        #expect(model.pendingValues(for: set, exercise: exercise, suggestion: nil).rpe == 6)
    }

    @Test("RPE above the table maximum clamps to 10")
    func sr_255d032c_ak_b4t2_rpeClampsHigh() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 11)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        #expect(model.pendingValues(for: set, exercise: exercise, suggestion: nil).rpe == 10)
    }

    @Test("An unset plan RPE (0) defaults to 8")
    func sr_255d032c_ak_b4t2_rpeDefaultsWhenUnset() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 0)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        #expect(model.pendingValues(for: set, exercise: exercise, suggestion: nil).rpe == 8)
    }

    @Test("Duration seeds from the row's plan")
    func sr_255d032c_ak_zbkq_durationSeedsFromPlan() {
        let exercise = Fixtures.exercise(sets: 1, duration: 30)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.durationSeconds == 30)
    }

    @Test("A .time exercise with no plan duration seeds defaultHoldSeconds")
    func sr_255d032c_ak_zbkq_timeExerciseSeedsDefaultHold() {
        let exercise = Fixtures.exercise(sets: 1)
        exercise.exercise = {
            let stretch = Exercise()
            stretch.kind = .stretch
            return stretch
        }()
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        model.defaultHoldSeconds = 45

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.durationSeconds == 45)
    }

    @Test("A .time exercise's plan duration still wins over the default")
    func sr_255d032c_ak_zbkq_timeExercisePlanDurationWinsOverDefault() {
        let exercise = Fixtures.exercise(sets: 1, duration: 20)
        exercise.exercise = {
            let stretch = Exercise()
            stretch.kind = .stretch
            return stretch
        }()
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        model.defaultHoldSeconds = 45

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.durationSeconds == 20)
    }

    @Test("A .reps exercise keeps a nil pending duration regardless of the default")
    func sr_255d032c_ak_zbkq_repsExerciseKeepsNilDuration() {
        let exercise = Fixtures.exercise(sets: 1)
        exercise.exercise = {
            let accessory = Exercise()
            accessory.kind = .accessory
            return accessory
        }()
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        model.defaultHoldSeconds = 45

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.durationSeconds == nil)
    }

    @Test("A bodyweight + weight row defaults its weight to the plan's added weight (issue #430)")
    func sr_255d032c_ak_n052_addedWeightDefaultsToPlanAddedWeight() {
        let exercise = Fixtures.exercise(sets: 1, reps: 8, weight: 10)
        exercise.exercise = {
            let pullUp = Exercise()
            pullUp.kind = .accessory
            pullUp.load = .bodyweightPlus
            return pullUp
        }()
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        let values = model.pendingValues(for: set, exercise: exercise, suggestion: nil)
        #expect(values.weight == 10)
        #expect(values.reps == 8)
    }
}

// MARK: - Mutations

@Suite("TrainingSessionModel mutations")
@MainActor
struct TrainingSessionModelMutationTests {

    @Test("stepWeight snaps an off-grid seeded weight onto the plate grid and marks the set touched")
    func sr_ad78b3c0_ak_yjp7_stepWeightSnapsAndTouches() {
        let exercise = Fixtures.exercise(sets: 1, weight: 10.75)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepWeight(1, set: set, exercise: exercise, suggestion: nil, stepKg: 2.5)

        #expect(model.pending[set.id]?.weight == 12.5)
        #expect(model.touched.contains(set.id))
    }

    @Test("setWeight rounds to 2 decimals, clamps at 0 and marks the set touched")
    func sr_ad78b3c0_ak_yjp7_setWeightRoundsAndClamps() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.setWeight(12.345, set: set, exercise: exercise, suggestion: nil)
        #expect(model.pending[set.id]?.weight == 12.35)
        #expect(model.touched.contains(set.id))

        model.setWeight(-5, set: set, exercise: exercise, suggestion: nil)
        #expect(model.pending[set.id]?.weight == 0)
    }

    @Test("setReps sets the value directly, clamps at 0 and marks the set touched")
    func sr_ad78b3c0_ak_yjp7_setRepsSetsValue() {
        let exercise = Fixtures.exercise(sets: 1, reps: 5)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.setReps(7, set: set, exercise: exercise, suggestion: nil)
        #expect(model.pendingValues(for: set, exercise: exercise, suggestion: nil).reps == 7)
        #expect(model.touched.contains(set.id))

        model.setReps(-2, set: set, exercise: exercise, suggestion: nil)
        #expect(model.pendingValues(for: set, exercise: exercise, suggestion: nil).reps == 0)
    }

    @Test("stepReps never drops below 0")
    func sr_ad78b3c0_ak_yjp7_stepRepsClampsAtZero() {
        let exercise = Fixtures.exercise(sets: 1, reps: 0)
        let set = Fixtures.addSet(to: exercise, index: 0, reps: 0)
        let model = TrainingSessionModel()

        model.stepReps(-1, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.reps == 0)
    }

    @Test("stepReps increments normally and marks the set touched")
    func sr_ad78b3c0_ak_yjp7_stepRepsIncrements() {
        let exercise = Fixtures.exercise(sets: 1, reps: 5)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepReps(1, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.reps == 6)
        #expect(model.touched.contains(set.id))
    }

    @Test("stepRPE moves in 0.5 steps")
    func sr_ad78b3c0_ak_yjp7_stepRPEMovesInHalfSteps() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 8)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepRPE(1, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.rpe == 8.5)
        #expect(model.touched.contains(set.id))
    }

    @Test("stepRPE clamps at the table maximum")
    func sr_ad78b3c0_ak_yjp7_stepRPEClampsHigh() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 8)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepRPE(20, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.rpe == RPETable.maxRPE)
    }

    @Test("stepRPE clamps at the table minimum")
    func sr_ad78b3c0_ak_yjp7_stepRPEClampsLow() {
        let exercise = Fixtures.exercise(sets: 1, rpe: 8)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepRPE(-20, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.rpe == RPETable.minRPE)
    }

    @Test("stepDuration moves in 5-second units")
    func sr_ad78b3c0_ak_yjp7_stepDurationMovesInFiveSecondUnits() {
        let exercise = Fixtures.exercise(sets: 1, duration: 30)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepDuration(1, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.durationSeconds == 35)
        #expect(model.touched.contains(set.id))
    }

    @Test("stepDuration never drops below 0")
    func sr_ad78b3c0_ak_yjp7_stepDurationClampsAtZero() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.stepDuration(-1, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.durationSeconds == 0)
    }

    @Test("setDuration clamps a negative value to 0")
    func sr_ad78b3c0_ak_yjp7_setDurationClampsNegative() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        model.setDuration(-10, set: set, exercise: exercise, suggestion: nil)

        #expect(model.pending[set.id]?.durationSeconds == 0)
    }

    @Test("clearPending removes both the pending entry and the touched flag")
    func sr_ad78b3c0_ak_yjp7_clearPendingRemovesBoth() {
        let exercise = Fixtures.exercise(sets: 1, weight: 50)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        model.stepWeight(1, set: set, exercise: exercise, suggestion: nil, stepKg: 2.5)
        #expect(model.pending[set.id] != nil)
        #expect(model.touched.contains(set.id))

        model.clearPending(for: set.id)

        #expect(model.pending[set.id] == nil)
        #expect(!model.touched.contains(set.id))
    }
}

// MARK: - Per-set target (gym-added exercises)

@Suite("TrainingSessionModel per-set target")
@MainActor
struct TrainingSessionModelTargetTests {

    @Test("An unset row falls back to the exercise's plan weight")
    func sr_255d032c_ak_szr5_unsetRowFallsBackToPlanWeight() {
        let exercise = Fixtures.exercise(sets: 1, weight: 81)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        #expect(model.targetWeight(for: set, exercise: exercise) == 81)
    }

    @Test("A target that resolves to 0 renders as nil, not a silent fallback")
    func sr_255d032c_ak_szr5_zeroTargetResolvesToNil() {
        let exercise = Fixtures.exercise(sets: 1, weight: 81)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        model.targetWeights[set.id] = 0

        #expect(model.targetWeight(for: set, exercise: exercise) == nil)
    }

    @Test("No target and no plan weight resolves to nil")
    func sr_255d032c_ak_szr5_noTargetNoPlanWeightIsNil() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()

        #expect(model.targetWeight(for: set, exercise: exercise) == nil)
    }

    @Test("stepTargetWeight only changes the stepped row, never a sibling row or the plan")
    func sr_ad78b3c0_ak_pr39_stepTargetWeightOnlyAffectsOneRow() {
        let exercise = Fixtures.exercise(sets: 2, weight: 50)
        let set0 = Fixtures.addSet(to: exercise, index: 0)
        let set1 = Fixtures.addSet(to: exercise, index: 1)
        let model = TrainingSessionModel()

        model.stepTargetWeight(1, set: set0, exercise: exercise, stepKg: 2.5)

        #expect(model.targetWeights[set0.id] == 52.5)
        #expect(model.targetWeight(for: set1, exercise: exercise) == 50)
        #expect(exercise.plannedWeightManual == 50)
    }

    @Test("stepTargetWeight never drops below 0")
    func sr_ad78b3c0_ak_pr39_stepTargetWeightClampsAtZero() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)
        let model = TrainingSessionModel()
        model.targetWeights[set.id] = 1

        model.stepTargetWeight(-1, set: set, exercise: exercise, stepKg: 2.5)

        #expect(model.targetWeights[set.id] == 0)
    }
}

// MARK: - Display rules

@Suite("TrainingSessionModel display rules")
@MainActor
struct TrainingSessionModelDisplayTests {

    @Test("activeSet returns the lowest-index open row")
    func sr_fd85c76d_ak_kxkc_activeSetReturnsLowestOpenRow() {
        let exercise = Fixtures.exercise(sets: 2)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        let openSet = Fixtures.addSet(to: exercise, index: 1)

        #expect(TrainingSessionModel.activeSet(in: exercise)?.id == openSet.id)
    }

    @Test("activeSet returns nil once every row is completed")
    func sr_fd85c76d_ak_kxkc_activeSetReturnsNilWhenAllDone() {
        let exercise = Fixtures.exercise(sets: 2)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1, weight: 90)

        #expect(TrainingSessionModel.activeSet(in: exercise) == nil)
    }

    @Test("isCompleted is true for a value-carrying set even without a completion stamp")
    func sr_fd85c76d_ak_t0w9_isCompletedTrueWithoutStamp() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0, weight: 100, completedAt: nil)

        #expect(TrainingSessionModel.isCompleted(set))
    }

    @Test("isCompleted is false for an unperformed, unstamped set")
    func sr_fd85c76d_ak_t0w9_isCompletedFalseForOpenSet() {
        let exercise = Fixtures.exercise(sets: 1)
        let set = Fixtures.addSet(to: exercise, index: 0)

        #expect(!TrainingSessionModel.isCompleted(set))
    }

    @Test("isExerciseDone is false for an exercise with zero logged sets")
    func sr_fd85c76d_ak_c6yk_isExerciseDoneFalseForNoSets() {
        let exercise = Fixtures.exercise(sets: 0)

        #expect(!TrainingSessionModel.isExerciseDone(exercise))
    }

    @Test("isExerciseDone is true once every logged set is completed")
    func sr_fd85c76d_ak_c6yk_isExerciseDoneTrueWhenAllCompleted() {
        let exercise = Fixtures.exercise(sets: 1)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)

        #expect(TrainingSessionModel.isExerciseDone(exercise))
    }

    @Test("setProgress is nil for an exercise with no logged sets")
    func sr_fd85c76d_ak_c9jw_setProgressNilForNoSets() {
        let exercise = Fixtures.exercise(sets: 0)

        #expect(TrainingSessionModel.setProgress(for: exercise) == nil)
    }

    @Test("setProgress reports the next open row as current out of the total row count")
    func sr_fd85c76d_ak_c9jw_setProgressReportsCurrentAndTotal() {
        let exercise = Fixtures.exercise(sets: 3)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1)
        Fixtures.addSet(to: exercise, index: 2)

        let progress = TrainingSessionModel.setProgress(for: exercise)
        #expect(progress?.current == 2)
        #expect(progress?.total == 3)
    }

    @Test("setProgress clamps current to total once every row is completed")
    func sr_fd85c76d_ak_c9jw_setProgressClampsCurrentWhenAllDone() {
        let exercise = Fixtures.exercise(sets: 2)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1, weight: 90)

        let progress = TrainingSessionModel.setProgress(for: exercise)
        #expect(progress?.current == 2)
        #expect(progress?.total == 2)
    }

    @Test("position names the row itself, also a logged row or an open row after the next one")
    func sr_fd85c76d_ak_c9jw_positionNamesTheRowItself() {
        let exercise = Fixtures.exercise(sets: 3)
        let first = Fixtures.addSet(to: exercise, index: 0, weight: 100)
        _ = Fixtures.addSet(to: exercise, index: 1)
        let third = Fixtures.addSet(to: exercise, index: 2)

        // Editing the logged first row: "Set 1 of 3", not the next open row.
        #expect(TrainingSessionModel.position(of: first, in: exercise)?.current == 1)
        #expect(TrainingSessionModel.position(of: third, in: exercise)?.current == 3)
        #expect(TrainingSessionModel.position(of: third, in: exercise)?.total == 3)
        #expect(TrainingSessionModel.position(of: LoggedSet(), in: exercise) == nil)
    }

    @Test("completedSetProgress reports the number actually completed out of the row count")
    func sr_fd85c76d_ak_c9jw_completedSetProgressReportsCompletedAndTotal() {
        let exercise = Fixtures.exercise(sets: 3)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1)
        Fixtures.addSet(to: exercise, index: 2)

        let progress = TrainingSessionModel.completedSetProgress(for: exercise)
        #expect(progress.completed == 1)
        #expect(progress.total == 3)
    }

    @Test("completedSetProgress falls back to 0/plannedSets when no sets are materialized")
    func sr_fd85c76d_ak_c9jw_completedSetProgressFallsBackToPlannedSets() {
        let exercise = Fixtures.exercise(sets: 4)

        let progress = TrainingSessionModel.completedSetProgress(for: exercise)
        #expect(progress.completed == 0)
        #expect(progress.total == 4)
    }

    @Test("completedSetProgress reads all-done as total/total")
    func sr_fd85c76d_ak_c9jw_completedSetProgressAllDone() {
        let exercise = Fixtures.exercise(sets: 2)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1, weight: 90)

        let progress = TrainingSessionModel.completedSetProgress(for: exercise)
        #expect(progress.completed == 2)
        #expect(progress.total == 2)
    }

    @Test("hasOpenSets is true when any exercise on the day still has an open set")
    func sr_fd85c76d_ak_ts2h_hasOpenSetsTrueWithOpenSet() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 1)
        exercise.day = day
        day.exercises.append(exercise)
        Fixtures.addSet(to: exercise, index: 0)

        #expect(TrainingSessionModel.hasOpenSets(day))
    }

    @Test("hasOpenSets is false once every exercise's sets are completed")
    func sr_fd85c76d_ak_ts2h_hasOpenSetsFalseWhenAllCompleted() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 1)
        exercise.day = day
        day.exercises.append(exercise)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)

        #expect(!TrainingSessionModel.hasOpenSets(day))
    }

    @Test("hasOpenSets is false for a day whose exercises carry no logged sets")
    func sr_fd85c76d_ak_ts2h_hasOpenSetsFalseForNoSets() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 1)
        exercise.day = day
        day.exercises.append(exercise)

        #expect(!TrainingSessionModel.hasOpenSets(day))
    }

    @Test("isFullyLogged is false for an empty day (no logged sets yet)")
    func sr_fd85c76d_ak_ts2h_isFullyLoggedFalseForEmptyDay() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 1)
        exercise.day = day
        day.exercises.append(exercise)

        #expect(!TrainingSessionModel.isFullyLogged(day))
    }

    @Test("isFullyLogged is true once every set is completed and at least one was performed")
    func sr_fd85c76d_ak_ts2h_isFullyLoggedTrueWhenAllCompletedAndPerformed() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 2)
        exercise.day = day
        day.exercises.append(exercise)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1, weight: 90)

        #expect(TrainingSessionModel.isFullyLogged(day))
    }

    @Test("isFullyLogged is false while one set remains open")
    func sr_fd85c76d_ak_ts2h_isFullyLoggedFalseWithOneOpenSet() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 2)
        exercise.day = day
        day.exercises.append(exercise)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)
        Fixtures.addSet(to: exercise, index: 1)

        #expect(!TrainingSessionModel.isFullyLogged(day))
    }
}

// MARK: - Exercise status (issue #415)

@Suite("PlannedExercise.status")
@MainActor
struct PlannedExerciseStatusTests {

    @Test("Defaults to .planned")
    func sr_fd85c76d_ak_d2c0_defaultsToPlanned() {
        let exercise = PlannedExercise()
        #expect(exercise.status == .planned)
    }

    @Test("Round-trips .skipped through statusRawValue")
    func sr_fd85c76d_ak_d2c0_roundTripsSkipped() {
        let exercise = PlannedExercise()
        exercise.status = .skipped
        #expect(exercise.statusRawValue == "skipped")
        #expect(exercise.status == .skipped)
    }

    @Test("An unknown raw value falls back to .planned")
    func sr_fd85c76d_ak_d2c0_unknownRawFallsBackToPlanned() {
        let exercise = PlannedExercise()
        exercise.statusRawValue = "bogus"
        #expect(exercise.status == .planned)
    }
}

// MARK: - Exercise resolution / skip interaction with day-level rules (issue #415)

@Suite("TrainingSessionModel exercise resolution")
@MainActor
struct TrainingSessionModelExerciseResolutionTests {

    @Test("hasOpenSets ignores a skipped exercise's own open rows")
    func sr_fd85c76d_ak_ts2h_hasOpenSetsIgnoresSkippedExercise() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 1)
        exercise.status = .skipped
        exercise.day = day
        day.exercises.append(exercise)
        Fixtures.addSet(to: exercise, index: 0)

        #expect(!TrainingSessionModel.hasOpenSets(day))
    }

    @Test(
        """
        isFullyLogged is true when a skipped exercise has open rows and another exercise is \
        fully logged with a performed set
        """
    )
    func sr_fd85c76d_ak_ts2h_isFullyLoggedTrueWithSkippedExerciseOpenAndOtherDone() {
        let day = TrainingDay()
        let skipped = Fixtures.exercise(sets: 1)
        skipped.status = .skipped
        skipped.day = day
        day.exercises.append(skipped)
        Fixtures.addSet(to: skipped, index: 0)

        let done = Fixtures.exercise(sets: 1)
        done.day = day
        day.exercises.append(done)
        Fixtures.addSet(to: done, index: 0, weight: 100)

        #expect(TrainingSessionModel.isFullyLogged(day))
    }

    @Test("isFullyLogged is false when every exercise is skipped with nothing performed")
    func sr_fd85c76d_ak_ts2h_isFullyLoggedFalseWhenAllSkippedNothingPerformed() {
        let day = TrainingDay()
        let exercise = Fixtures.exercise(sets: 1)
        exercise.status = .skipped
        exercise.day = day
        day.exercises.append(exercise)
        Fixtures.addSet(to: exercise, index: 0)

        #expect(!TrainingSessionModel.isFullyLogged(day))
    }

    @Test("isExerciseResolved is true for a skipped exercise even with open rows")
    func sr_fd85c76d_ak_c6yk_isExerciseResolvedTrueForSkipped() {
        let exercise = Fixtures.exercise(sets: 1)
        exercise.status = .skipped
        Fixtures.addSet(to: exercise, index: 0)

        #expect(TrainingSessionModel.isExerciseResolved(exercise))
    }

    @Test("isExerciseResolved is true for a fully-logged exercise")
    func sr_fd85c76d_ak_c6yk_isExerciseResolvedTrueForDone() {
        let exercise = Fixtures.exercise(sets: 1)
        Fixtures.addSet(to: exercise, index: 0, weight: 100)

        #expect(TrainingSessionModel.isExerciseResolved(exercise))
    }

    @Test("isExerciseResolved is false for an open, not-skipped exercise")
    func sr_fd85c76d_ak_c6yk_isExerciseResolvedFalseForOpen() {
        let exercise = Fixtures.exercise(sets: 1)
        Fixtures.addSet(to: exercise, index: 0)

        #expect(!TrainingSessionModel.isExerciseResolved(exercise))
    }
}

// MARK: - Delete undo

@Suite("TrainingSessionModel delete undo")
@MainActor
struct TrainingSessionModelDeleteUndoTests {

    @Test("hasDeleted is false before anything is recorded and popDeleted on an empty stack returns nil")
    func sr_022ab33d_ak_nzf7_emptyStackStartsEmpty() {
        let exercise = Fixtures.exercise(sets: 1)
        let model = TrainingSessionModel()

        #expect(!model.hasDeleted(exerciseID: exercise.id))
        #expect(model.popDeleted(exerciseID: exercise.id) == nil)
    }

    @Test("recordDeleted/popDeleted pop in LIFO order and carry this session's pending state")
    func sr_022ab33d_ak_nzf7_lifoOrderAndSnapshotCarriesPendingState() {
        let exercise = Fixtures.exercise(sets: 2, weight: 100)
        let set0 = Fixtures.addSet(to: exercise, index: 0, reps: 5, weight: 100, durationSeconds: 12)
        let set1 = Fixtures.addSet(to: exercise, index: 1, reps: 3, weight: 80)
        let model = TrainingSessionModel()

        // Pending + touched + a per-set target on set0 so the snapshot has something to carry.
        model.stepWeight(1, set: set0, exercise: exercise, suggestion: nil, stepKg: 2.5)
        model.targetWeights[set0.id] = 105

        model.recordDeleted(set0, exerciseID: exercise.id)
        model.recordDeleted(set1, exerciseID: exercise.id)
        #expect(model.hasDeleted(exerciseID: exercise.id))

        let poppedSet1 = model.popDeleted(exerciseID: exercise.id)
        #expect(poppedSet1?.setIndex == 1)
        #expect(poppedSet1?.reps == 3)
        #expect(poppedSet1?.weight == 80)

        let poppedSet0 = model.popDeleted(exerciseID: exercise.id)
        #expect(poppedSet0?.setIndex == 0)
        #expect(poppedSet0?.reps == 5)
        #expect(poppedSet0?.weight == 100)
        #expect(poppedSet0?.pending?.weight == 102.5)
        #expect(poppedSet0?.wasTouched == true)
        #expect(poppedSet0?.targetWeight == 105)
        #expect(poppedSet0?.durationSeconds == 12)

        #expect(!model.hasDeleted(exerciseID: exercise.id))
        #expect(model.popDeleted(exerciseID: exercise.id) == nil)
    }
}

// MARK: - Previous-week memo

/// `TrainingSessionModel.previousWeekSet(for:exercise:)` — the memoized wrapper around
/// `SessionSuggestions.previousWeekSet`. Needs a real `ModelContainer`-backed graph (unlike
/// the detached `Fixtures` above) since the underlying lookup walks `day.cycle.block` — the
/// graph-building pattern mirrors `SessionSuggestionsPreviousWeekTests` in
/// `SessionSuggestionsTests.swift`.
@Suite("TrainingSessionModel.previousWeekSet — memo")
@MainActor
struct TrainingSessionModelPreviousWeekMemoTests {

    /// Builds a `context`-inserted block with `weeks` cycles, one day and one planned exercise
    /// per cycle, all sharing the same library exercise so identity matching lines up across
    /// weeks.
    private func makeBlock(weeks: Int, in context: ModelContext) -> TrainingBlock {
        let profile = AthleteProfile()
        context.insert(profile)
        let exercise = Exercise()
        exercise.name = "Squat"
        exercise.profile = profile
        context.insert(exercise)

        let block = TrainingBlock()
        block.profile = profile
        context.insert(block)

        for week in 0..<weeks {
            let cycle = TrainingCycle()
            cycle.name = "W\(week + 1)"
            cycle.sortOrder = week
            cycle.block = block
            block.cycles.append(cycle)
            context.insert(cycle)
            let day = TrainingDay()
            day.sortOrder = 0
            day.cycle = cycle
            cycle.days.append(day)
            context.insert(day)
            let planned = PlannedExercise()
            planned.exercise = exercise
            planned.sortOrder = 0
            planned.plannedSets = 3
            planned.day = day
            day.exercises.append(planned)
            context.insert(planned)
        }
        return block
    }

    /// Appends a logged set to the planned exercise of `cycle`'s (only) day.
    @discardableResult
    private func logSet(
        weight: Double, reps: Int, setIndex: Int, cycle: TrainingCycle, in context: ModelContext
    ) -> LoggedSet {
        let planned = cycle.sortedDays[0].sortedExercises[0]
        let set = LoggedSet()
        set.setIndex = setIndex
        set.reps = reps
        set.weight = weight
        set.exercise = planned
        planned.loggedSets.append(set)
        context.insert(set)
        return set
    }

    private func currentSet(cycle: TrainingCycle, setIndex: Int) -> LoggedSet {
        let planned = cycle.sortedDays[0].sortedExercises[0]
        let set = LoggedSet()
        set.setIndex = setIndex
        set.exercise = planned
        planned.loggedSets.append(set)
        return set
    }

    @Test("first call matches SessionSuggestions.previousWeekSet")
    func sr_16115378_ak_xv2d_firstCallMatchesSessionSuggestions() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = makeBlock(weeks: 2, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        logSet(weight: 100, reps: 5, setIndex: 0, cycle: w1, in: context)

        let w2Set = currentSet(cycle: w2, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let model = TrainingSessionModel()

        let expected = SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned)
        #expect(expected?.weight == 100)
        #expect(model.previousWeekSet(for: w2Set, exercise: planned) == expected)
    }

    @Test("memoization: a later mutation of last week's weight doesn't change the cached result")
    func sr_16115378_ak_xv2d_memoizationHoldsStaleValue() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = makeBlock(weeks: 2, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        let w1Set = logSet(weight: 100, reps: 5, setIndex: 0, cycle: w1, in: context)

        let w2Set = currentSet(cycle: w2, setIndex: 0)
        let planned = w2.sortedDays[0].sortedExercises[0]
        let model = TrainingSessionModel()

        #expect(model.previousWeekSet(for: w2Set, exercise: planned)?.weight == 100)

        // Mutate the previous week's logged weight AFTER the first (caching) call.
        w1Set.weight = 120

        // The model still returns the ORIGINAL memoized value...
        #expect(model.previousWeekSet(for: w2Set, exercise: planned)?.weight == 100)
        // ...while the uncached SessionSuggestions call reflects the new weight, proving the
        // model's result really is a cache hit rather than a coincidence.
        #expect(SessionSuggestions.previousWeekSet(for: w2Set, exercise: planned)?.weight == 120)
    }

    @Test("nil results are cached too, until clearPreviousWeekSets repopulates them")
    func sr_16115378_ak_xv2d_nilResultsAreCachedUntilCleared() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        // Single-week block: no previous cycle exists yet, so the lookup starts out nil.
        let block = makeBlock(weeks: 1, in: context)
        let w1 = block.sortedCycles[0]
        let set = currentSet(cycle: w1, setIndex: 0)
        let planned = w1.sortedDays[0].sortedExercises[0]
        let model = TrainingSessionModel()

        #expect(model.previousWeekSet(for: set, exercise: planned) == nil)

        // Add a "previous" week after the first call by inserting a new cycle before w1 — the
        // memoized nil should stick even though a real counterpart now exists.
        let w0 = TrainingCycle()
        w0.name = "W0"
        w0.sortOrder = -1
        w0.block = block
        block.cycles.append(w0)
        context.insert(w0)
        let w0Day = TrainingDay()
        w0Day.sortOrder = 0
        w0Day.cycle = w0
        w0.days.append(w0Day)
        context.insert(w0Day)
        let w0Planned = PlannedExercise()
        w0Planned.exercise = planned.exercise
        w0Planned.sortOrder = 0
        w0Planned.plannedSets = 3
        w0Planned.day = w0Day
        w0Day.exercises.append(w0Planned)
        context.insert(w0Planned)
        let w0Set = LoggedSet()
        w0Set.setIndex = 0
        w0Set.reps = 5
        w0Set.weight = 90
        w0Set.exercise = w0Planned
        w0Planned.loggedSets.append(w0Set)
        context.insert(w0Set)

        #expect(SessionSuggestions.previousWeekSet(for: set, exercise: planned)?.weight == 90)
        #expect(model.previousWeekSet(for: set, exercise: planned) == nil)

        model.clearPreviousWeekSets()

        #expect(model.previousWeekSet(for: set, exercise: planned)?.weight == 90)
    }

    @Test("deleteSet/undoDeleteSet reindex the survivors and invalidate the memo (issue #158)")
    func sr_16115378_ak_xv2d_reindexingMutationsInvalidateTheMemo() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = makeBlock(weeks: 2, in: context)
        let w1 = block.sortedCycles[0]
        let w2 = block.sortedCycles[1]
        // Distinct weights per row last week so a stale (unshifted) memo is distinguishable.
        logSet(weight: 100, reps: 5, setIndex: 0, cycle: w1, in: context)
        logSet(weight: 110, reps: 5, setIndex: 1, cycle: w1, in: context)
        logSet(weight: 120, reps: 5, setIndex: 2, cycle: w1, in: context)
        // This week's three open rows.
        let set0 = logSet(weight: 0, reps: 0, setIndex: 0, cycle: w2, in: context)
        let set1 = logSet(weight: 0, reps: 0, setIndex: 1, cycle: w2, in: context)
        let set2 = logSet(weight: 0, reps: 0, setIndex: 2, cycle: w2, in: context)
        let planned = w2.sortedDays[0].sortedExercises[0]

        // The real store path, so the delete/undo below run exactly what the app runs.
        let store = SessionLogStore()
        let ctx = SessionContext(context: context, allMetrics: [], snapshots: [], increment: 2.5)

        // Memoize all three rows first — the pre-delete state the rendered cards would hold.
        #expect(store.model.previousWeekSet(for: set0, exercise: planned)?.weight == 100)
        #expect(store.model.previousWeekSet(for: set1, exercise: planned)?.weight == 110)
        #expect(store.model.previousWeekSet(for: set2, exercise: planned)?.weight == 120)

        // Deleting the first row reindexes the survivors to setIndex 0/1 — their previous-week
        // counterparts shift with them; stale memo entries would keep showing 110/120.
        store.deleteSet(set0, exercise: planned, in: ctx)
        #expect(set1.setIndex == 0)
        #expect(set2.setIndex == 1)
        #expect(store.model.previousWeekSet(for: set1, exercise: planned)?.weight == 100)
        #expect(store.model.previousWeekSet(for: set2, exercise: planned)?.weight == 110)

        // Undo re-inserts at the original position and reindexes back to 0/1/2 — the memo must
        // drop again so the shifted-back rows resolve to their original counterparts.
        store.undoDeleteSet(for: planned, in: ctx)
        #expect(set1.setIndex == 1)
        #expect(set2.setIndex == 2)
        let restored = try #require(planned.sortedLoggedSets.first { $0.setIndex == 0 })
        #expect(store.model.previousWeekSet(for: restored, exercise: planned)?.weight == 100)
        #expect(store.model.previousWeekSet(for: set1, exercise: planned)?.weight == 110)
        #expect(store.model.previousWeekSet(for: set2, exercise: planned)?.weight == 120)
    }
}
