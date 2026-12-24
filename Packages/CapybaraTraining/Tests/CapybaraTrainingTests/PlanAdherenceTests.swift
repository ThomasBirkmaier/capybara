import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The block statistics sheet's plan-vs-actual engine: plan completion, extra work, sets with
/// full reps and the RPE deviation in RPE points (issue #505) over a block's resolved
/// (`.completed`/`.skipped`) days.
@Suite("PlanAdherence")
@MainActor
struct PlanAdherenceTests {

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        return Store(container: container, profile: profile)
    }

    private func makeExercise(
        _ name: String, store: Store, kind: ExerciseKind = .accessory,
        target: SetTarget = .reps, loaded: SetLoad = .loaded
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.target = target
        metric.load = loaded
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeDay(
        _ store: Store, date: Date = Date(), status: TrainingDayStatus = .completed
    ) -> TrainingDay {
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block
        store.context.insert(cycle)
        let day = TrainingDay(); day.date = date; day.cycle = cycle; day.status = status
        store.context.insert(day)
        return day
    }

    @discardableResult
    private func plan(
        _ metric: Exercise, sets: Int, reps: Int, rpe: Double = 0,
        weight: Double? = nil, day: TrainingDay, store: Store
    ) -> PlannedExercise {
        let exercise = PlannedExercise()
        exercise.exercise = metric
        exercise.plannedSets = sets
        exercise.plannedReps = reps
        exercise.targetRPE = rpe
        exercise.plannedWeightManual = weight
        exercise.sortOrder = day.exercises.count
        exercise.day = day
        store.context.insert(exercise)
        return exercise
    }

    @discardableResult
    private func logSet(
        _ exercise: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        rpe: Double? = nil, durationSeconds: Double? = nil, store: Store
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        set.completedAt = Date()
        set.exercise = exercise
        store.context.insert(set)
        return set
    }

    // MARK: - Plan completion

    @Test("completion = performed planned sets ÷ planned; .planned days excluded from the basis")
    func sr_ea98d9eb_ak_q7sr_completionCountsPerformedPlannedSets() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let completedDay = makeDay(store, status: .completed)
        let plannedDay = makeDay(store, status: .planned)
        let slot = plan(squat, sets: 4, reps: 5, weight: 100, day: completedDay, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, store: store)
        logSet(slot, index: 1, reps: 5, weight: 100, store: store)
        logSet(slot, index: 2, reps: 5, weight: 100, store: store)
        // Set 3 never logged (skipped in effect).
        plan(squat, sets: 3, reps: 5, weight: 100, day: plannedDay, store: store) // must not count

        let summary = PlanAdherence.summary(days: [completedDay, plannedDay])
        #expect(summary.planCompletion == 3.0 / 4.0)
        #expect(summary.days.count == 1)
        #expect(summary.days[0].dayID == completedDay.id)
    }

    /// Code review E3: the app lays every planned row out when a session opens, so a set left out
    /// is a row with weight 0, not a missing row. It must count as not done.
    @Test("a laid-out row left at weight 0 counts as not done")
    func sr_ea98d9eb_ak_q7sr_laidOutRowLeftOutIsNotDone() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let day = makeDay(store, status: .completed)
        let slot = plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, store: store)
        logSet(slot, index: 1, reps: 5, weight: 100, store: store)
        logSet(slot, index: 2, store: store)  // laid out on opening, never done

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.planCompletion == 2.0 / 3.0)
    }

    @Test("a skipped day adds its plan to the denominator but contributes nothing to actuals")
    func sr_ea98d9eb_ak_q7sr_skippedDayAddsDenominatorNoActuals() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let completedDay = makeDay(store, date: Date(timeIntervalSince1970: 0), status: .completed)
        let skippedDay = makeDay(store, date: Date(timeIntervalSince1970: 86_400), status: .skipped)
        let completedSlot = plan(squat, sets: 2, reps: 5, weight: 100, day: completedDay, store: store)
        logSet(completedSlot, index: 0, reps: 5, weight: 100, store: store)
        logSet(completedSlot, index: 1, reps: 5, weight: 100, store: store)
        plan(squat, sets: 2, reps: 5, weight: 100, day: skippedDay, store: store) // never logged

        let summary = PlanAdherence.summary(days: [completedDay, skippedDay])
        // 2 performed ÷ (2 + 2) planned = 0.5 — the skipped day's plan still counts.
        #expect(summary.planCompletion == 0.5)
        let skippedBreakdown = try #require(summary.days.first { $0.dayID == skippedDay.id })
        #expect(skippedBreakdown.planCompletion == 0)
        #expect(skippedBreakdown.extraExercises == 0)
        #expect(skippedBreakdown.extraSets == 0)
        #expect(skippedBreakdown.repsComparedSets == 0)
        #expect(skippedBreakdown.rpeDeviation == nil)
    }

    @Test("nil completion when nothing is planned on resolved days")
    func sr_ea98d9eb_ak_q7sr_nilCompletionWhenNothingPlanned() throws {
        let store = try makeStore()
        let day = makeDay(store, status: .completed)
        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.planCompletion == nil)
        #expect(summary.days.count == 1)
        #expect(summary.days[0].planCompletion == nil)
    }

    // MARK: - Extra work

    @Test("gym-added slot counts once as an extra exercise; its sets never count as extra sets")
    func sr_ea98d9eb_ak_gk72_gymAddedSlotCountsOnceAsExtraExercise() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, status: .completed)
        let gymAdded = plan(curls, sets: 0, reps: 0, day: day, store: store)
        logSet(gymAdded, index: 0, reps: 10, weight: 20, store: store)
        logSet(gymAdded, index: 1, reps: 10, weight: 20, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.extraExercises == 1)
        #expect(summary.extraSets == 0)
    }

    @Test("a planned slot with plannedSets 2 and 3 performed sets contributes 1 extra set")
    func sr_ea98d9eb_ak_gk72_plannedSlotExtraSets() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", store: store)
        let day = makeDay(store, status: .completed)
        let slot = plan(bench, sets: 2, reps: 5, weight: 60, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 60, store: store)
        logSet(slot, index: 1, reps: 5, weight: 60, store: store)
        logSet(slot, index: 2, reps: 5, weight: 60, store: store) // gym-added third set

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.extraExercises == 0)
        #expect(summary.extraSets == 1)
    }

    // MARK: - Sets with full reps (issue #505)

    @Test("full reps counts sets reaching their planned reps, out of the sets compared, unweighted")
    func sr_daeb09b9_ak_yn8j_fullRepsCountsSets() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let bench = makeExercise("Bench", store: store)
        let pushUp = makeExercise("Push-Up", store: store, loaded: .bodyweight)
        let day = makeDay(store, status: .completed)
        // Squat: 6 of 5 planned reps (full), heavy.
        let squatSlot = plan(squat, sets: 1, reps: 5, day: day, store: store)
        logSet(squatSlot, index: 0, reps: 6, weight: 100, store: store)
        // Bench: 8 of 10 (short), 10 of 10 (full).
        let benchSlot = plan(bench, sets: 2, reps: 10, day: day, store: store)
        logSet(benchSlot, index: 0, reps: 10, weight: 50, store: store)
        logSet(benchSlot, index: 1, reps: 8, weight: 50, store: store)
        // Bodyweight counts the same: 12 of 10 (full).
        let pushUpSlot = plan(pushUp, sets: 1, reps: 10, day: day, store: store)
        logSet(pushUpSlot, index: 0, reps: 12, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.fullRepsSets == 3)
        #expect(summary.repsComparedSets == 4)
        #expect(summary.days.first?.fullRepsSets == 3)
        #expect(summary.days.first?.repsComparedSets == 4)
    }

    // MARK: - RPE gating

    @Test("RPE pairs without a logged actual RPE, or with plan.rpe 0, are excluded; nil when none eligible")
    func sr_daeb09b9_ak_k065_rpeGating() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let bench = makeExercise("Bench", store: store)
        let row = makeExercise("Row", store: store)
        let day = makeDay(store, status: .completed)

        // Eligible: plan.rpe 8, actual rpe 9 → deviation +1 RPE point.
        let squatSlot = plan(squat, sets: 1, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        logSet(squatSlot, index: 0, reps: 5, weight: 100, rpe: 9, store: store)
        // Ineligible: plan.rpe 8 but no logged actual RPE.
        let benchSlot = plan(bench, sets: 1, reps: 5, rpe: 8, weight: 50, day: day, store: store)
        logSet(benchSlot, index: 0, reps: 5, weight: 50, store: store)
        // Ineligible: plan.rpe 0 (unrated plan) even though an actual RPE was logged.
        let rowSlot = plan(row, sets: 1, reps: 5, rpe: 0, weight: 40, day: day, store: store)
        logSet(rowSlot, index: 0, reps: 5, weight: 40, rpe: 7, store: store)

        let summary = PlanAdherence.summary(days: [day])
        let actual = try #require(summary.rpeDeviation)
        #expect(abs(actual - 1.0) < 0.0001)
    }

    @Test("RPE deviation is the plain mean in RPE points, one vote per set, never tonnage-weighted")
    func sr_daeb09b9_ak_k065_rpeDeviationInPointsPerSet() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, status: .completed)
        // Squat (heavy): +1 and +0.5 over plan RPE 8.
        let squatSlot = plan(squat, sets: 2, reps: 5, rpe: 8, weight: 150, day: day, store: store)
        logSet(squatSlot, index: 0, reps: 5, weight: 150, rpe: 9, store: store)
        logSet(squatSlot, index: 1, reps: 5, weight: 150, rpe: 8.5, store: store)
        // Curls (light): −1.5 under plan RPE 8.
        let curlSlot = plan(curls, sets: 1, reps: 12, rpe: 8, weight: 15, day: day, store: store)
        logSet(curlSlot, index: 0, reps: 12, weight: 15, rpe: 6.5, store: store)

        let summary = PlanAdherence.summary(days: [day])
        // (1 + 0.5 − 1.5) / 3 = 0 — a tonnage weighting would have let the squat dominate.
        let overall = try #require(summary.rpeDeviation)
        #expect(abs(overall) < 0.0001)
        // Per main lift: only the squat, +0.75 over 2 sets; curls is no main lift.
        #expect(summary.mainLifts.count == 1)
        let lift = try #require(summary.mainLifts.first)
        #expect(lift.id == squat.id)
        #expect(lift.name == "Squat")
        #expect(abs(lift.rpeDeviation - 0.75) < 0.0001)
        #expect(lift.ratedSets == 2)
    }

    @Test("per-main-lift deviations pool across days and are ordered by name")
    func sr_daeb09b9_ak_vgf2_mainLiftDeviationsAcrossDays() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let bench = makeExercise("Bench", store: store, kind: .mainLift)
        let dayOne = makeDay(store, date: Date(timeIntervalSince1970: 0))
        let dayTwo = makeDay(store, date: Date(timeIntervalSince1970: 86_400))
        let squatOne = plan(squat, sets: 1, reps: 5, rpe: 8, weight: 100, day: dayOne, store: store)
        logSet(squatOne, index: 0, reps: 5, weight: 100, rpe: 9, store: store)
        let squatTwo = plan(squat, sets: 1, reps: 5, rpe: 8, weight: 100, day: dayTwo, store: store)
        logSet(squatTwo, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        let benchTwo = plan(bench, sets: 1, reps: 5, rpe: 8, weight: 80, day: dayTwo, store: store)
        logSet(benchTwo, index: 0, reps: 5, weight: 80, rpe: 7.5, store: store)

        let summary = PlanAdherence.summary(days: [dayOne, dayTwo])
        #expect(summary.mainLifts.map(\.name) == ["Bench", "Squat"])
        #expect(summary.mainLifts.map(\.rpeDeviation) == [-0.5, 0.5])
        #expect(summary.mainLifts.map(\.ratedSets) == [1, 2])
    }

    @Test("nil RPE deviation when no pair is eligible")
    func sr_daeb09b9_ak_k065_nilRPEWhenNoneEligible() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let day = makeDay(store, status: .completed)
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, store: store) // no logged RPE

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.rpeDeviation == nil)
    }

    // MARK: - Substitution / gym-added basis membership

    @Test("a substituted slot (loggedExercise set) stays in the adherence basis")
    func sr_ea98d9eb_ak_wqbc_substitutionStaysInBasis() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let legPress = makeExercise("Leg Press", store: store)
        let day = makeDay(store, status: .completed)
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        slot.loggedExercise = legPress
        logSet(slot, index: 0, reps: 5, weight: 120, rpe: 8, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.planCompletion == 1.0)
        #expect(summary.fullRepsSets == 1) // 5 actual vs 5 planned reps
        #expect(summary.repsComparedSets == 1)
        #expect(summary.rpeDeviation == 0)
    }

    @Test("gym-added slots feed only extra work, never the reps/RPE adherence basis")
    func sr_ea98d9eb_ak_gk72_gymAddedSlotsExcludedFromAdherenceBasis() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, status: .completed)
        let gymAdded = plan(curls, sets: 0, reps: 0, day: day, store: store)
        logSet(gymAdded, index: 0, reps: 12, weight: 20, rpe: 8, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.extraExercises == 1)
        #expect(summary.repsComparedSets == 0)
        #expect(summary.rpeDeviation == nil)
        #expect(summary.mainLifts.isEmpty)
        #expect(summary.planCompletion == nil) // no plannedSets anywhere in this basis
    }

    // MARK: - Per-day breakdown

    @Test("days array covers exactly the resolved days in date order; a single-day block's day figures equal the block figures")
    func sr_daeb09b9_ak_vgf2_perDayBreakdownMatchesSingleDayBlock() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let day = makeDay(store, status: .completed)
        let slot = plan(squat, sets: 2, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        logSet(slot, index: 0, reps: 6, weight: 100, rpe: 9, store: store)
        logSet(slot, index: 1, reps: 5, weight: 100, rpe: 8, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.days.count == 1)
        let breakdown = summary.days[0]
        #expect(breakdown.dayID == day.id)
        #expect(breakdown.date == day.date)
        #expect(breakdown.status == .completed)
        #expect(breakdown.planCompletion == summary.planCompletion)
        #expect(breakdown.extraExercises == summary.extraExercises)
        #expect(breakdown.extraSets == summary.extraSets)
        #expect(breakdown.fullRepsSets == summary.fullRepsSets)
        #expect(breakdown.repsComparedSets == summary.repsComparedSets)
        #expect(breakdown.rpeDeviation == summary.rpeDeviation)
    }

    @Test("multi-day: days are ordered by date, and .planned days are absent from the array")
    func sr_daeb09b9_ak_vgf2_multiDayOrderingExcludesPlannedDays() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let dayLate = makeDay(store, date: Date(timeIntervalSince1970: 2 * 86_400), status: .completed)
        let dayEarly = makeDay(store, date: Date(timeIntervalSince1970: 0), status: .skipped)
        let dayPlanned = makeDay(store, date: Date(timeIntervalSince1970: 86_400), status: .planned)
        plan(squat, sets: 1, reps: 5, day: dayLate, store: store)
        plan(squat, sets: 1, reps: 5, day: dayEarly, store: store)
        plan(squat, sets: 1, reps: 5, day: dayPlanned, store: store)

        let summary = PlanAdherence.summary(days: [dayLate, dayEarly, dayPlanned])
        #expect(summary.days.map(\.dayID) == [dayEarly.id, dayLate.id])
    }

    // MARK: - Cycle-major ordering (issue #296)

    @Test("cycle-major ordering: an edited date that would interleave under date-sort stays grouped by cycle")
    func sr_daeb09b9_ak_vgf2_cycleMajorOrderingOverridesEditedDate() throws {
        let store = try makeStore()
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let cycleA = TrainingCycle(); cycleA.block = block; cycleA.sortOrder = 0; cycleA.name = "Week 1"
        store.context.insert(cycleA)
        let cycleB = TrainingCycle(); cycleB.block = block; cycleB.sortOrder = 1; cycleB.name = "Week 2"
        store.context.insert(cycleB)

        // Cycle A's day was edited to a LATER date than cycle B's day — under plain date-sort
        // this would interleave the cycles; cycle-major ordering must keep A's day first anyway.
        let dayA = TrainingDay()
        dayA.date = Date(timeIntervalSince1970: 10 * 86_400); dayA.cycle = cycleA; dayA.status = .completed
        store.context.insert(dayA)
        let dayB = TrainingDay()
        dayB.date = Date(timeIntervalSince1970: 0); dayB.cycle = cycleB; dayB.status = .completed
        store.context.insert(dayB)

        let squat = makeExercise("Squat", store: store)
        plan(squat, sets: 1, reps: 5, day: dayA, store: store)
        plan(squat, sets: 1, reps: 5, day: dayB, store: store)

        let summary = PlanAdherence.summary(days: [dayA, dayB])
        #expect(summary.days.map(\.dayID) == [dayA.id, dayB.id])
        #expect(summary.days[0].cycleID == cycleA.id)
        #expect(summary.days[0].cycleName == "Week 1")
        #expect(summary.days[1].cycleID == cycleB.id)
        #expect(summary.days[1].cycleName == "Week 2")
    }

    @Test("a day with no cycle (defensive) sorts into a trailing bucket, never dropped")
    func sr_daeb09b9_ak_vgf2_nilCycleSortsTrailing() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let cycledDay = makeDay(store, date: Date(timeIntervalSince1970: 100_000), status: .completed)
        // cycle intentionally left nil — the defensive case, should not occur in practice.
        let orphanDay = TrainingDay()
        orphanDay.date = Date(timeIntervalSince1970: 0); orphanDay.status = .completed
        store.context.insert(orphanDay)
        plan(squat, sets: 1, reps: 5, day: cycledDay, store: store)
        plan(squat, sets: 1, reps: 5, day: orphanDay, store: store)

        let summary = PlanAdherence.summary(days: [cycledDay, orphanDay])
        // The orphan day has the EARLIER date but must still trail the cycled day.
        #expect(summary.days.map(\.dayID) == [cycledDay.id, orphanDay.id])
        #expect(summary.days[1].cycleID == nil)
        #expect(summary.days[1].cycleName == nil)
    }

    @Test("cycleID/cycleName are threaded from the day's cycle")
    func sr_daeb09b9_ak_vgf2_cycleIdentityIsThreaded() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; cycle.name = "Peak week"
        store.context.insert(cycle)
        let day = TrainingDay(); day.date = Date(); day.cycle = cycle; day.status = .completed
        store.context.insert(day)
        plan(squat, sets: 1, reps: 5, day: day, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.days.count == 1)
        #expect(summary.days[0].cycleID == cycle.id)
        #expect(summary.days[0].cycleName == "Peak week")
    }

    // MARK: - Empty input

    @Test("empty days ⇒ empty summary")
    func sr_ea98d9eb_ak_q7sr_emptyDaysYieldsEmptySummary() throws {
        let summary = PlanAdherence.summary(days: [])
        #expect(summary == .empty)
    }

    // MARK: - Exercise-level skip (issue #415)

    @Test("Skipping an exercise (PlannedExercise.status) leaves planCompletion and the planned-set denominator unchanged")
    func sr_ea98d9eb_ak_wqbc_exerciseSkipLeavesPlanCompletionUnchanged() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, status: .completed)
        let squatSlot = plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store)
        logSet(squatSlot, index: 0, reps: 5, weight: 100, store: store)
        logSet(squatSlot, index: 1, reps: 5, weight: 100, store: store)
        // Set 2 never logged.
        let curlSlot = plan(curls, sets: 2, reps: 10, weight: 20, day: day, store: store)
        logSet(curlSlot, index: 0, reps: 10, weight: 20, store: store)

        let before = PlanAdherence.summary(days: [day])

        // The exercise-level status field is unrelated to the day-level `.skipped` status
        // `PlanAdherence` reads — it doesn't inspect `PlannedExercise.status` at all.
        curlSlot.status = .skipped

        let after = PlanAdherence.summary(days: [day])

        #expect(before.planCompletion == 3.0 / 5.0)
        #expect(after.planCompletion == before.planCompletion)
        #expect(after == before)
    }

    // MARK: - AMRAP (issue #408)

    @Test("an AMRAP set is excluded from the full-reps count but still counts for completion")
    func sr_daeb09b9_ak_yn8j_amrapSetExcludedFromRepsDeviation() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let day = makeDay(store)
        let slot = plan(squat, sets: 2, reps: 5, weight: 100, day: day, store: store)
        slot.setPlanOverrides = [SetPlan(reps: 5, rpe: 0), SetPlan(reps: 5, rpe: 0, isAMRAP: true)]
        logSet(slot, index: 0, reps: 5, weight: 100, store: store)
        logSet(slot, index: 1, reps: 10, weight: 100, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.fullRepsSets == 1)
        #expect(summary.repsComparedSets == 1)
        #expect(summary.planCompletion == 1)
    }

    @Test("a slot of only AMRAP sets compares no sets for full reps")
    func sr_daeb09b9_ak_yn8j_allAMRAPSlotYieldsNilRepsDeviation() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store)
        let day = makeDay(store)
        let slot = plan(squat, sets: 2, reps: 5, weight: 100, day: day, store: store)
        slot.updateSetPlans(Array(repeating: SetPlan(reps: 5, rpe: 0, isAMRAP: true), count: 2))
        logSet(slot, index: 0, reps: 9, weight: 100, store: store)
        logSet(slot, index: 1, reps: 8, weight: 100, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.repsComparedSets == 0)
        #expect(summary.planCompletion == 1)
    }

    @Test("a stale AMRAP flag on a time-target exercise does not exclude the set")
    func sr_daeb09b9_ak_yn8j_amrapOnTimeTargetIsIgnored() throws {
        let store = try makeStore()
        let plank = makeExercise("Plank", store: store, target: .time, loaded: .bodyweight)
        let day = makeDay(store)
        let slot = plan(plank, sets: 1, reps: 10, day: day, store: store)
        slot.setPlanOverrides = [SetPlan(reps: 10, rpe: 0, isAMRAP: true)]
        logSet(slot, index: 0, reps: 5, durationSeconds: 30, store: store)

        let summary = PlanAdherence.summary(days: [day])
        #expect(summary.repsComparedSets == 1)
        #expect(summary.fullRepsSets == 0) // 5 of 10 planned reps
    }
}
