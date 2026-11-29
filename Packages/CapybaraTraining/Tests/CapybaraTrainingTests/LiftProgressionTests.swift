import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The Exercise segment's engine (issue #416): per-exercise plan-vs-actual points across a block,
/// built from each day's pooled top set — planned via `resolvedSetPlans`, actual via
/// `performedSets` — plus the estimated-1RM/record read shared with the in-session celebration.
@Suite("LiftProgression")
@MainActor
struct LiftProgressionTests {

    private struct Store {
        var container: ModelContainer
        var profile: AthleteProfile
        var block: TrainingBlock
        var cycle1: TrainingCycle
        var cycle2: TrainingCycle
        var context: ModelContext { container.mainContext }
    }

    /// A block with two cycles (issue #416's plan requires ≥ 2 so `allDays` order and
    /// `cycleNumber`/`cycleName` are exercised).
    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        let block = TrainingBlock(); block.profile = profile
        container.mainContext.insert(block)
        let cycle1 = TrainingCycle(); cycle1.block = block; cycle1.sortOrder = 0; cycle1.isRoot = true
        container.mainContext.insert(cycle1)
        let cycle2 = TrainingCycle(); cycle2.block = block; cycle2.sortOrder = 1
        container.mainContext.insert(cycle2)
        return Store(container: container, profile: profile, block: block, cycle1: cycle1, cycle2: cycle2)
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
        _ store: Store, cycle: TrainingCycle, date: Date = Date(),
        status: TrainingDayStatus = .planned, sortOrder: Int = 0
    ) -> TrainingDay {
        let day = TrainingDay()
        day.date = date; day.cycle = cycle; day.status = status; day.sortOrder = sortOrder
        store.context.insert(day)
        return day
    }

    @discardableResult
    private func plan(
        _ metric: Exercise, sets: Int, reps: Int, rpe: Double = 0,
        weight: Double? = nil, durationSeconds: Double? = nil,
        day: TrainingDay, store: Store, sortOrder: Int? = nil
    ) -> PlannedExercise {
        let exercise = PlannedExercise()
        exercise.exercise = metric
        exercise.plannedSets = sets
        exercise.plannedReps = reps
        exercise.targetRPE = rpe
        exercise.plannedWeightManual = weight
        exercise.plannedDurationManual = durationSeconds
        exercise.sortOrder = sortOrder ?? day.exercises.count
        exercise.day = day
        store.context.insert(exercise)
        return exercise
    }

    @discardableResult
    private func logSet(
        _ exercise: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        rpe: Double? = nil, durationSeconds: Double? = nil, completedAt: Date = Date(), store: Store
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        set.completedAt = completedAt
        set.exercise = exercise
        store.context.insert(set)
        return set
    }

    /// A bare `LiftPoint` for the pure `runs`/`todayMarker`/`comparison` tests, which don't need a
    /// SwiftData-backed fixture.
    private func makePoint(
        index: Int, date: Date = Date(), plannedRPE: Double? = nil,
        plannedWeightMin: Double? = nil, plannedWeightMax: Double? = nil, actualWeight: Double? = nil
    ) -> LiftProgression.LiftPoint {
        LiftProgression.LiftPoint(
            id: UUID(), index: index, date: date, cycleID: nil, cycleName: "", cycleNumber: 1,
            status: .completed, plannedRPE: plannedRPE,
            plannedWeightMin: plannedWeightMin, plannedWeightMax: plannedWeightMax, actualWeight: actualWeight
        )
    }

    // MARK: - Options

    @Test("options groups slots by effective exercise id, dropping empty slots, main-first / plannedSets desc / name")
    func sr_9c0095a9_ak_xw7s_optionsGroupingAndOrder() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curls = makeExercise("Curls", store: store)
        let rows = makeExercise("Rows", store: store)
        let day = makeDay(store, cycle: store.cycle1)

        plan(squat, sets: 3, reps: 5, day: day, store: store)
        plan(curls, sets: 4, reps: 10, day: day, store: store)
        plan(rows, sets: 4, reps: 10, day: day, store: store)
        // Empty slot (no exercise assigned) must be dropped.
        let emptySlot = PlannedExercise(); emptySlot.day = day; emptySlot.sortOrder = 99
        store.context.insert(emptySlot)

        let options = LiftProgression.options(in: store.block)
        #expect(options.map(\.name) == ["Squat", "Curls", "Rows"])
        #expect(options[0].isMainLift)
        #expect(options[0].plannedSets == 3)
    }

    @Test("a substituted slot pools under the substitute exercise, not the originally planned one")
    func sr_9c0095a9_ak_xw7s_optionsGroupBySubstitute() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let lunge = makeExercise("Lunge", store: store)
        let day = makeDay(store, cycle: store.cycle1)
        let slot = plan(squat, sets: 3, reps: 5, day: day, store: store)
        slot.loggedExercise = lunge

        let options = LiftProgression.options(in: store.block)
        #expect(options.map(\.id) == [lunge.id])
        #expect(options.first?.name == "Lunge")
    }

    @Test("options is empty for a block with no planned exercises")
    func sr_9c0095a9_ak_xw7s_optionsEmptyBlock() throws {
        let store = try makeStore()
        #expect(LiftProgression.options(in: store.block).isEmpty)
    }

    // MARK: - Resolve

    @Test("resolve returns the selected option, not just the first one")
    func sr_9c0095a9_ak_xw7s_resolveKeepsTheSelection() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let bench = makeExercise("Bench Press", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1)
        plan(squat, sets: 1, reps: 5, day: day, store: store)
        plan(bench, sets: 1, reps: 5, day: day, store: store)
        let options = LiftProgression.options(in: store.block)
        try #require(options.count == 2)
        let last = try #require(options.last)
        #expect(LiftProgression.resolve(selected: last.id, in: options)?.id == last.id)
    }

    @Test("resolve falls back to the first option for a stale or absent selection, preserves an available one")
    func sr_9c0095a9_ak_xw7s_resolveFallsBackToFirst() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1)
        plan(squat, sets: 1, reps: 5, day: day, store: store)
        let options = LiftProgression.options(in: store.block)

        #expect(LiftProgression.resolve(selected: nil, in: options)?.id == squat.id)
        #expect(LiftProgression.resolve(selected: UUID(), in: options)?.id == squat.id)
        #expect(LiftProgression.resolve(selected: squat.id, in: options)?.id == squat.id)
    }

    @Test("resolve is nil for an empty options list")
    func sr_9c0095a9_ak_xw7s_resolveEmptyOptions() {
        #expect(LiftProgression.resolve(selected: nil, in: []) == nil)
    }

    // MARK: - Charts per axis

    @Test("charts picks the axis set from target/load: loaded reps, bodyweight reps, .time (loaded or bodyweight)")
    func sr_9c0095a9_ak_fb17_chartsPerAxis() {
        let loadedReps = LiftProgression.LiftOption(
            id: UUID(), name: "Squat", isMainLift: true, plannedSets: 1, target: .reps, load: .loaded
        )
        let bodyweightReps = LiftProgression.LiftOption(
            id: UUID(), name: "Push-Up", isMainLift: false, plannedSets: 1, target: .reps, load: .bodyweight
        )
        let loadedTime = LiftProgression.LiftOption(
            id: UUID(), name: "Weighted Plank", isMainLift: false, plannedSets: 1, target: .time, load: .loaded
        )
        let bodyweightTime = LiftProgression.LiftOption(
            id: UUID(), name: "Plank", isMainLift: false, plannedSets: 1, target: .time, load: .bodyweight
        )
        #expect(loadedReps.charts == [.estimatedOneRM, .rpe, .weight, .reps])
        #expect(bodyweightReps.charts == [.rpe, .reps])
        #expect(loadedTime.charts == [.rpe, .duration])
        #expect(bodyweightTime.charts == [.rpe, .duration])
    }

    @Test("charts for bodyweight + weight reps: RPE, top-set added weight, reps — no 1RM (issue #430)")
    func sr_9c0095a9_ak_fb17_chartsForBodyweightPlus() {
        let weighted = LiftProgression.LiftOption(
            id: UUID(), name: "Pull-Up", isMainLift: false, plannedSets: 1, target: .reps, load: .bodyweightPlus
        )
        let weightedTime = LiftProgression.LiftOption(
            id: UUID(), name: "Weighted Hang", isMainLift: false, plannedSets: 1, target: .time,
            load: .bodyweightPlus
        )
        #expect(weighted.charts == [.rpe, .addedWeight, .reps])
        #expect(weightedTime.charts == [.rpe, .duration])
    }

    // MARK: - Points: selection, order, index, pooling

    @Test("points includes only days that plan the exercise, in allDays (cycle-then-day) order, 0-based index")
    func sr_9c0095a9_ak_s4z7_pointsOnlyMatchingDaysInOrder() throws {
        let store = try makeStore()
        store.cycle2.name = "Peak"
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let curls = makeExercise("Curls", store: store)
        let day1 = makeDay(store, cycle: store.cycle1, date: Date(timeIntervalSince1970: 1 * 86_400), sortOrder: 0)
        let day2 = makeDay(store, cycle: store.cycle1, date: Date(timeIntervalSince1970: 2 * 86_400), sortOrder: 1)
        let day3 = makeDay(store, cycle: store.cycle2, date: Date(timeIntervalSince1970: 3 * 86_400), sortOrder: 0)
        plan(squat, sets: 1, reps: 5, rpe: 8, day: day1, store: store)
        plan(curls, sets: 1, reps: 10, day: day2, store: store) // no squat on this day
        plan(squat, sets: 1, reps: 5, rpe: 8, day: day3, store: store)

        let points = LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat, curls], snapshots: []
        )
        #expect(points.map(\.id) == [day1.id, day3.id])
        #expect(points.map(\.index) == [0, 1])
        #expect(points[1].cycleNumber == 2)
        #expect(points[1].cycleName == "Peak")
    }

    @Test("two slots referencing the same exercise on one day pool into a single point")
    func sr_9c0095a9_ak_s4z7_pointsPoolTwoSlotsSameDay() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slotA = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store, sortOrder: 0)
        let slotB = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store, sortOrder: 1)
        logSet(slotA, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        logSet(slotB, index: 0, reps: 5, weight: 110, rpe: 9, store: store)

        let points = LiftProgression.points(in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [])
        #expect(points.count == 1)
        #expect(points.first?.actualWeight == 110)
    }

    // MARK: - Planned top set

    @Test("planned top set: accessory ramp picks the heaviest planned set")
    func sr_9c0095a9_ak_tv2z_plannedTopSetAccessoryRamp() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, cycle: store.cycle1)
        let slot = plan(curls, sets: 0, reps: 0, day: day, store: store)
        slot.updateSetPlans([
            SetPlan(reps: 5, rpe: 6, weight: 60),
            SetPlan(reps: 3, rpe: 7, weight: 80),
            SetPlan(reps: 1, rpe: 8, weight: 95)
        ])

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: curls.id, allMetrics: [curls], snapshots: []
        ).first)
        #expect(point.plannedWeight == 95)
        #expect(point.plannedReps == 1)
        #expect(point.plannedRPE == 8)
        // Manual/no-1RM accessory: no range to derive a band from.
        #expect(point.plannedWeightMin == nil)
        #expect(point.plannedWeightMax == nil)
    }

    @Test("planned top set tie-break: equal weight picks the first planned set, never the higher RPE (issue #504)")
    func sr_9c0095a9_ak_tv2z_plannedTopSetTieBreakByPosition() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, cycle: store.cycle1)
        let slot = plan(curls, sets: 0, reps: 0, day: day, store: store)
        slot.updateSetPlans([
            SetPlan(reps: 5, rpe: 6, weight: 80),
            SetPlan(reps: 5, rpe: 9, weight: 80)
        ])
        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: curls.id, allMetrics: [curls], snapshots: []
        ).first)
        #expect(point.plannedRPE == 6)
    }

    @Test("planned top set for a main lift resolves weight/min/max from the block-pinned 1RM range")
    func sr_9c0095a9_ak_tv2z_plannedTopSetMainLiftBlockPin() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        store.block.plannedOneRepMaxes = [squat.id: 140]
        let day = makeDay(store, cycle: store.cycle1)
        plan(squat, sets: 3, reps: 5, rpe: 8, day: day, store: store)

        let range = try #require(WeightSuggestion.range(oneRM: 140, reps: 5, targetRPE: 8))
        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.plannedWeight == range.mid)
        #expect(point.plannedWeightMin == range.min)
        #expect(point.plannedWeightMax == range.max)
        // workingOneRM is set on a still-.planned (untrained) day too.
        #expect(point.workingOneRM == 140)
        #expect(point.status == .planned)
    }

    @Test("planned top set for a variation derives its working 1RM as base × factor")
    func sr_9c0095a9_ak_tv2z_plannedTopSetVariation() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let highBar = makeExercise("High-Bar Squat", store: store, kind: .variation)
        highBar.oneRMBaseExerciseId = squat.id
        highBar.oneRMFactor = 0.9
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        let day = makeDay(store, cycle: store.cycle1)
        plan(highBar, sets: 3, reps: 5, rpe: 8, day: day, store: store)

        let range = try #require(WeightSuggestion.range(oneRM: 90, reps: 5, targetRPE: 8))
        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: highBar.id, allMetrics: [squat, highBar], snapshots: [snapshot]
        ).first)
        #expect(point.workingOneRM == 90)
        #expect(point.plannedWeight == range.mid)
    }

    // MARK: - Actual top set

    @Test("actual top set is the heaviest performed set, with its own reps/RPE — skipped sets ignored")
    func sr_9c0095a9_ak_f9p4_actualTopSetHeaviestPerformed() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 3, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, rpe: 7, store: store)
        logSet(slot, index: 1, reps: 5, weight: 110, rpe: 8.5, store: store)
        logSet(slot, index: 2, reps: 5, weight: 0, rpe: 10, store: store) // skipped (weight 0)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.actualWeight == 110)
        #expect(point.actualReps == 5)
        #expect(point.firstWorkingSetRPE == 8.5)
        #expect(point.lastSetRPE == 8.5) // the skipped set is not the last performed one
    }

    // MARK: - First working set and last set (issue #504)

    @Test("5×5 at one weight: the first set is the first working set, the last set carries the fatigue")
    func sr_9c0095a9_ak_f9p4_fiveByFiveFirstAndLastSet() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 5, reps: 5, rpe: 8, day: day, store: store)
        for (index, rpe) in [7.0, 7.5, 8, 8.5, 9].enumerated() {
            logSet(slot, index: index, reps: index == 4 ? 4 : 5, weight: 100, rpe: rpe, store: store)
        }

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.firstWorkingSetRPE == 7)
        #expect(point.lastSetRPE == 9)
        // Weight and reps stay at the top set, which is now the first one.
        #expect(point.actualWeight == 100)
        #expect(point.actualReps == 5)
    }

    @Test("top set + backoff sets: the top set is the first working set, the last backoff the last set")
    func sr_9c0095a9_ak_f9p4_topSetAndBackoffFirstAndLastSet() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 4, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 3, weight: 140, rpe: 8, store: store)
        logSet(slot, index: 1, reps: 5, weight: 120, rpe: 7, store: store)
        logSet(slot, index: 2, reps: 5, weight: 120, rpe: 7.5, store: store)
        logSet(slot, index: 3, reps: 5, weight: 120, rpe: 8.5, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.firstWorkingSetRPE == 8)
        #expect(point.lastSetRPE == 8.5)
        #expect(point.actualWeight == 140)
        #expect(point.actualReps == 3)
    }

    @Test("an unrated first working set stays nil; the last set falls back to the last rated one")
    func sr_9c0095a9_ak_f9p4_firstAndLastSetWithoutRPE() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 3, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, rpe: nil, store: store)
        logSet(slot, index: 1, reps: 5, weight: 100, rpe: 8, store: store)
        logSet(slot, index: 2, reps: 5, weight: 100, rpe: nil, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.firstWorkingSetRPE == nil)
        #expect(point.lastSetRPE == 8)
        #expect(point.actualWeight == 100)
    }

    @Test(".planned and .skipped days carry planned values but report no actuals")
    func sr_9c0095a9_ak_f9p4_plannedAndSkippedDaysHaveNoActuals() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let plannedDay = makeDay(store, cycle: store.cycle1, status: .planned, sortOrder: 0)
        let skippedDay = makeDay(store, cycle: store.cycle1, status: .skipped, sortOrder: 1)
        plan(squat, sets: 1, reps: 5, rpe: 8, day: plannedDay, store: store)
        plan(squat, sets: 1, reps: 5, rpe: 8, day: skippedDay, store: store)

        let points = LiftProgression.points(in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [])
        #expect(points.count == 2)
        for point in points {
            #expect(point.plannedRPE == 8)
            #expect(point.actualWeight == nil)
            #expect(point.firstWorkingSetRPE == nil)
            #expect(point.actualReps == nil)
        }
    }

    // MARK: - Gaps

    @Test("planned RPE 0 (unrated) resolves to nil, never zero")
    func sr_9c0095a9_ak_f9p4_plannedRPEZeroIsNil() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1)
        plan(squat, sets: 1, reps: 5, rpe: 0, day: day, store: store)
        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.plannedRPE == nil)
    }

    @Test("a performed set missing an RPE resolves firstWorkingSetRPE to nil, and estimatedOneRM to nil")
    func sr_9c0095a9_ak_f9p4_firstWorkingSetRPEMissingIsNil() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 100, rpe: nil, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.actualWeight == 100)
        #expect(point.firstWorkingSetRPE == nil)
        #expect(point.estimatedOneRM == nil) // no rated set ⇒ no estimate either
    }

    // MARK: - Estimated 1RM

    @Test("estimatedOneRM is the max implied 1RM across sets — a lighter, easier set can win over the top set")
    func sr_9c0095a9_ak_jws2_estimatedOneRMMaxAcrossSets() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 2, reps: 5, rpe: 8, day: day, store: store)
        // Heavier top set at a grinding RPE 10.
        logSet(slot, index: 0, reps: 5, weight: 105, rpe: 10, store: store)
        // Lighter set at an easier RPE 7 implies a higher 1RM despite the lower weight.
        logSet(slot, index: 1, reps: 5, weight: 100, rpe: 7, store: store)

        let topEstimate = try #require(OneRepMax.estimated(weight: 105, reps: 5, rpe: 10))
        let lightEstimate = try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 7))
        #expect(lightEstimate > topEstimate) // sanity: the lighter set really does imply more

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(point.estimatedOneRM == lightEstimate)
        // The top SET by weight is still the one reflected in actualWeight/firstWorkingSetRPE.
        #expect(point.actualWeight == 105)
        #expect(point.firstWorkingSetRPE == 10)
        #expect(point.lastSetRPE == 7)
    }

    @Test("estimatedOneRM ignores sets under RPE 7 or above 8 reps (issue #503); only such sets ⇒ nil, no ★")
    func sr_9c0095a9_ak_jws2_estimatedOneRMOnlyFromReliableSets() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let base = StrengthSnapshot()
        base.effectiveDate = Date(timeIntervalSince1970: 0)
        base.oneRepMaxes = [squat.id: 100]
        base.profile = store.profile
        store.context.insert(base)

        let mixedDay = makeDay(store, cycle: store.cycle1, status: .completed)
        let mixed = plan(squat, sets: 3, reps: 5, rpe: 8, day: mixedDay, store: store)
        logSet(mixed, index: 0, reps: 5, weight: 100, rpe: 8, store: store)
        // Both of these would imply a far higher max than the RPE 8 set.
        logSet(mixed, index: 1, reps: 5, weight: 100, rpe: 6, store: store)
        logSet(mixed, index: 2, reps: 12, weight: 80, rpe: 9, store: store)

        let weakDay = makeDay(store, cycle: store.cycle2, status: .completed)
        let weak = plan(squat, sets: 2, reps: 10, rpe: 6, day: weakDay, store: store)
        logSet(weak, index: 0, reps: 5, weight: 120, rpe: 6.5, store: store)
        logSet(weak, index: 1, reps: 10, weight: 100, rpe: 10, store: store)

        let points = LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [base]
        )
        try #require(points.count == 2)
        #expect(points[0].estimatedOneRM == OneRepMax.estimated(weight: 100, reps: 5, rpe: 8))
        #expect(points[1].estimatedOneRM == nil)
        #expect(!points[1].isRecord) // 120 × 5 @ 6.5 and 100 × 10 @ 10 both clear 100 kg on paper
        #expect(points[1].actualWeight == 120) // the top set itself is still shown
    }

    // MARK: - Non-loaded axes

    @Test("bodyweight exercise ranks by reps: nil weight/e1RM/working/record")
    func sr_9c0095a9_ak_tdzz_bodyweightRanksByReps() throws {
        let store = try makeStore()
        let pushUp = makeExercise("Push-Up", store: store, loaded: .bodyweight)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(pushUp, sets: 2, reps: 12, rpe: 7, day: day, store: store)
        logSet(slot, index: 0, reps: 12, rpe: 7, store: store)
        logSet(slot, index: 1, reps: 15, rpe: 8, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: pushUp.id, allMetrics: [pushUp], snapshots: []
        ).first)
        #expect(point.actualReps == 15)
        #expect(point.firstWorkingSetRPE == 8)
        #expect(point.actualWeight == nil)
        #expect(point.estimatedOneRM == nil)
        #expect(point.workingOneRM == nil)
        #expect(!point.isRecord)
    }

    @Test(".time exercise ranks by duration")
    func sr_9c0095a9_ak_tdzz_timeRanksByDuration() throws {
        let store = try makeStore()
        let plank = makeExercise("Plank", store: store, target: .time, loaded: .bodyweight)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(plank, sets: 2, reps: 0, rpe: 7, durationSeconds: 30, day: day, store: store)
        logSet(slot, index: 0, rpe: 7, durationSeconds: 30, store: store)
        logSet(slot, index: 1, rpe: 8, durationSeconds: 45, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: plank.id, allMetrics: [plank], snapshots: []
        ).first)
        #expect(point.actualDuration == 45)
        #expect(point.firstWorkingSetRPE == 8)
    }

    // MARK: - Record (issue #416: the ★ annotation, `OneRepMax.newRecord` shared with the celebration)

    @Test("isRecord fires for a main lift whose completed set beats the tracked max at the time")
    func sr_9c0095a9_ak_j4d7_isRecordFiresForMainLift() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSince1970: 0)
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = store.profile
        store.context.insert(snapshot)

        let day = makeDay(
            store, cycle: store.cycle1, date: Date(timeIntervalSince1970: 100 * 86_400), status: .completed
        )
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 110, rpe: 8, completedAt: day.date, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [snapshot],
            increment: 2.5, oneRMIncrement: 0.5
        ).first)
        #expect(point.isRecord)
    }

    @Test("isRecord never fires for an accessory, even with record-worthy numbers")
    func sr_9c0095a9_ak_j4d7_isRecordNeverFiresForAccessory() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", store: store)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(curls, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 110, rpe: 8, completedAt: day.date, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: curls.id, allMetrics: [curls], snapshots: []
        ).first)
        #expect(!point.isRecord)
    }

    @Test("isRecord never fires for a variation, even with record-worthy numbers")
    func sr_9c0095a9_ak_j4d7_isRecordNeverFiresForVariation() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let highBar = makeExercise("High-Bar Squat", store: store, kind: .variation)
        highBar.oneRMBaseExerciseId = squat.id
        highBar.oneRMFactor = 0.9
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSince1970: 0)
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        let day = makeDay(
            store, cycle: store.cycle1, date: Date(timeIntervalSince1970: 100 * 86_400), status: .completed
        )
        let slot = plan(highBar, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 110, rpe: 8, completedAt: day.date, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: highBar.id, allMetrics: [squat, highBar], snapshots: [snapshot]
        ).first)
        #expect(!point.isRecord)
    }

    @Test("isRecord doesn't fire when there is no tracked max before the set")
    func sr_9c0095a9_ak_j4d7_isRecordNoTrackedMax() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 110, rpe: 8, completedAt: day.date, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: []
        ).first)
        #expect(!point.isRecord)
    }

    @Test("isRecord doesn't fire when the only qualifying snapshot is dated after the set (the adopted value itself)")
    func sr_9c0095a9_ak_j4d7_isRecordSnapshotAfterSetDoesNotCount() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let day = makeDay(
            store, cycle: store.cycle1, date: Date(timeIntervalSince1970: 100 * 86_400), status: .completed
        )
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 5, weight: 110, rpe: 8, completedAt: day.date, store: store)

        // Only snapshot is the adopted value itself, dated the SAME day — not strictly before.
        let adopted = StrengthSnapshot()
        adopted.effectiveDate = day.date
        adopted.oneRepMaxes = [squat.id: 135]
        adopted.profile = store.profile
        store.context.insert(adopted)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [adopted]
        ).first)
        #expect(!point.isRecord)
    }

    @Test("isRecord never fires on a planned day (no completed sets to test)")
    func sr_9c0095a9_ak_j4d7_isRecordNeverOnPlannedDay() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        let day = makeDay(store, cycle: store.cycle1, status: .planned)
        plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [snapshot]
        ).first)
        #expect(!point.isRecord)
    }

    @Test("isRecord's current ignores the block's frozen 1RM pin — it tests against the live tracked max")
    func sr_9c0095a9_ak_j4d7_isRecordIgnoresBlockPin() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        // Block pinned low (80); the live snapshot (150, before the set) is what the record tests against.
        store.block.plannedOneRepMaxes = [squat.id: 80]
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSince1970: 0)
        snapshot.oneRepMaxes = [squat.id: 150]
        snapshot.profile = store.profile
        store.context.insert(snapshot)

        let day = makeDay(
            store, cycle: store.cycle1, date: Date(timeIntervalSince1970: 100 * 86_400), status: .completed
        )
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        // 82 kg would beat the pinned 80, but not the live 150 max — must NOT read as a record.
        logSet(slot, index: 0, reps: 5, weight: 82, rpe: 8, completedAt: day.date, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [snapshot]
        ).first)
        #expect(!point.isRecord)
        // The PLANNED line still honors the block's pin, unlike the record test.
        #expect(point.workingOneRM == 80)
    }

    @Test("two records adopted the same session both still read as records — the later adoption overwrites the earlier's snapshot in place")
    func sr_9c0095a9_ak_j4d7_isRecordSameDayTwoAdoptionsBothCount() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let bench = makeExercise("Bench", store: store, kind: .mainLift)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current

        let base = StrengthSnapshot()
        base.effectiveDate = Date(timeIntervalSince1970: 0)
        base.oneRepMaxes = [squat.id: 100, bench.id: 100]
        base.profile = store.profile
        store.context.insert(base)
        var snapshots: [StrengthSnapshot] = [base]

        let dayDate = Date(timeIntervalSince1970: 100 * 86_400 + 12 * 3_600)
        let day = makeDay(store, cycle: store.cycle1, date: dayDate, status: .completed)
        let squatSlot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        let benchSlot = plan(bench, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(
            squatSlot, index: 0, reps: 5, weight: 110, rpe: 8,
            completedAt: dayDate.addingTimeInterval(600), store: store
        )
        logSet(
            benchSlot, index: 0, reps: 5, weight: 110, rpe: 8,
            completedAt: dayDate.addingTimeInterval(2_400), store: store
        )

        // Squat's record is adopted first (+11 min); bench's adoption (+41 min) overwrites the
        // SAME snapshot in place (`OneRepMax.record`'s same-day rule) rather than creating a new
        // one — the bug this regression guards against.
        let squatValue = try #require(OneRepMax.newRecord(
            weight: 110, reps: 5, rpe: 8, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ))
        let squatSnapshot = OneRepMax.record(
            squatValue, for: squat.id, profile: store.profile, snapshots: snapshots, context: store.context,
            calendar: calendar, now: dayDate.addingTimeInterval(660), source: .projected
        )
        if !snapshots.contains(where: { $0 === squatSnapshot }) { snapshots.append(squatSnapshot) }

        let benchValue = try #require(OneRepMax.newRecord(
            weight: 110, reps: 5, rpe: 8, current: 100, increment: 2.5, oneRMIncrement: 0.5
        ))
        let benchSnapshot = OneRepMax.record(
            benchValue, for: bench.id, profile: store.profile, snapshots: snapshots, context: store.context,
            calendar: calendar, now: dayDate.addingTimeInterval(2_460), source: .projected
        )
        if !snapshots.contains(where: { $0 === benchSnapshot }) { snapshots.append(benchSnapshot) }

        let squatPoint = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat, bench], snapshots: snapshots,
            increment: 2.5, oneRMIncrement: 0.5, calendar: calendar
        ).first)
        let benchPoint = try #require(LiftProgression.points(
            in: store.block, exerciseID: bench.id, allMetrics: [squat, bench], snapshots: snapshots,
            increment: 2.5, oneRMIncrement: 0.5, calendar: calendar
        ).first)
        #expect(squatPoint.isRecord)
        #expect(benchPoint.isRecord)
    }

    @Test("a same-day .entered snapshot still serves as the record baseline, unlike a same-day .projected adoption")
    func sr_9c0095a9_ak_j4d7_isRecordSameDayEnteredSnapshotStillBaseline() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", store: store, kind: .mainLift)
        let dayDate = Date(timeIntervalSince1970: 100 * 86_400 + 12 * 3_600)
        let day = makeDay(store, cycle: store.cycle1, date: dayDate, status: .completed)
        let slot = plan(squat, sets: 1, reps: 5, rpe: 8, day: day, store: store)
        logSet(
            slot, index: 0, reps: 5, weight: 110, rpe: 8,
            completedAt: dayDate.addingTimeInterval(600), store: store
        )

        let entered = StrengthSnapshot()
        entered.effectiveDate = dayDate.addingTimeInterval(60)
        entered.oneRepMaxes = [squat.id: 150]
        entered.oneRMSources = [squat.id: .entered]
        entered.profile = store.profile
        store.context.insert(entered)
        // An earlier-day 100 the set WOULD beat — so wrongly stepping back past the same-day
        // `.entered` 150 would flip this to a record.
        let earlier = StrengthSnapshot()
        earlier.effectiveDate = Date(timeIntervalSince1970: 0)
        earlier.oneRepMaxes = [squat.id: 100]
        earlier.profile = store.profile
        store.context.insert(earlier)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: squat.id, allMetrics: [squat], snapshots: [earlier, entered]
        ).first)
        #expect(!point.isRecord)
    }

    // MARK: - Runs

    @Test("runs splits into contiguous groups at points without a value")
    func sr_9c0095a9_ak_qhz9_runsSplitAtGaps() {
        let points = [
            makePoint(index: 0, plannedRPE: 7),
            makePoint(index: 1, plannedRPE: nil),
            makePoint(index: 2, plannedRPE: 8),
            makePoint(index: 3, plannedRPE: 9)
        ]
        let runs = LiftProgression.runs(of: points) { $0.plannedRPE != nil }
        #expect(runs.map { $0.map(\.index) } == [[0], [2, 3]])
    }

    @Test("runs of an all-gap series is empty")
    func sr_9c0095a9_ak_qhz9_runsAllGaps() {
        let points = [makePoint(index: 0, plannedRPE: nil), makePoint(index: 1, plannedRPE: nil)]
        #expect(LiftProgression.runs(of: points) { $0.plannedRPE != nil }.isEmpty)
    }

    // MARK: - Today marker

    @Test("todayMarker is nil when every point is already past")
    func sr_9c0095a9_ak_qhz9_todayMarkerAllPast() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15)))
        let points = [
            makePoint(index: 0, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)))),
            makePoint(index: 1, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10))))
        ]
        #expect(LiftProgression.todayMarker(in: points, now: now, calendar: calendar) == nil)
    }

    @Test("todayMarker is nil when every point is upcoming, including one dated today")
    func sr_9c0095a9_ak_qhz9_todayMarkerAllFuture() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)))
        let points = [
            makePoint(index: 0, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)))),
            makePoint(index: 1, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10))))
        ]
        #expect(LiftProgression.todayMarker(in: points, now: now, calendar: calendar) == nil)
    }

    @Test("todayMarker sits half a step before the first upcoming session; today counts as not yet past")
    func sr_9c0095a9_ak_qhz9_todayMarkerMix() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10)))
        let points = [
            makePoint(index: 0, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)))),
            makePoint(index: 1, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10)))),
            makePoint(index: 2, date: try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 20))))
        ]
        #expect(LiftProgression.todayMarker(in: points, now: now, calendar: calendar) == 0.5)
    }

    // MARK: - Comparison

    @Test("comparison counts logged points against their planned band, skipping points missing either side")
    func sr_9c0095a9_ak_qhz9_comparisonCounts() {
        let points = [
            makePoint(index: 0, plannedWeightMin: 95, plannedWeightMax: 105, actualWeight: 110), // above
            makePoint(index: 1, plannedWeightMin: 95, plannedWeightMax: 105, actualWeight: 100),  // on plan
            makePoint(index: 2, plannedWeightMin: 95, plannedWeightMax: 105, actualWeight: 90),   // below
            makePoint(index: 3, plannedWeightMin: 95, plannedWeightMax: 105, actualWeight: nil)   // missing actual
        ]
        let comparison = LiftProgression.comparison(
            of: points,
            planned: { point in
                guard let min = point.plannedWeightMin, let max = point.plannedWeightMax else { return nil }
                return min...max
            },
            actual: \.actualWeight
        )
        #expect(comparison.above == 1)
        #expect(comparison.onPlan == 1)
        #expect(comparison.below == 1)
    }

    // MARK: - Bodyweight + weight (issue #430)

    @Test("bodyweight + weight top set ranks added weight first, then reps (planned and actual)")
    func sr_9c0095a9_ak_tdzz_bodyweightPlusTopSetRanksAddedWeightThenReps() throws {
        let store = try makeStore()
        let pullUp = makeExercise("Pull-Up", store: store, loaded: .bodyweightPlus)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(pullUp, sets: 0, reps: 0, day: day, store: store)
        slot.updateSetPlans([
            SetPlan(reps: 12, rpe: 7, weight: 0),
            SetPlan(reps: 8, rpe: 8, weight: 10),
            SetPlan(reps: 6, rpe: 9, weight: 10)
        ])
        logSet(slot, index: 0, reps: 12, weight: 0, rpe: 7, store: store)
        logSet(slot, index: 1, reps: 8, weight: 10, rpe: 8, store: store)
        logSet(slot, index: 2, reps: 6, weight: 10, rpe: 9, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: pullUp.id, allMetrics: [pullUp], snapshots: []
        ).first)
        #expect(point.plannedWeight == 10)
        #expect(point.plannedReps == 8)
        #expect(point.plannedRPE == 8)
        #expect(point.actualWeight == 10)
        #expect(point.actualReps == 8)
        #expect(point.firstWorkingSetRPE == 8)
    }

    @Test("an all-bodyweight day falls back to reps for the top set and plots 0 added weight")
    func sr_9c0095a9_ak_tdzz_bodyweightPlusAllBodyweightFallsBackToReps() throws {
        let store = try makeStore()
        let pullUp = makeExercise("Pull-Up", store: store, loaded: .bodyweightPlus)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(pullUp, sets: 0, reps: 0, day: day, store: store)
        slot.updateSetPlans([
            SetPlan(reps: 6, rpe: 8),
            SetPlan(reps: 12, rpe: 7),
            SetPlan(reps: 8, rpe: 8)
        ])
        logSet(slot, index: 0, reps: 6, weight: 0, rpe: 8, store: store)
        logSet(slot, index: 1, reps: 12, weight: 0, rpe: 7, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: pullUp.id, allMetrics: [pullUp], snapshots: []
        ).first)
        #expect(point.plannedReps == 12)
        #expect(point.plannedWeight == 0)
        #expect(point.actualReps == 12)
        #expect(point.actualWeight == 0)
    }

    @Test("a still-planned bodyweight + weight day plots a planned 0 and no actual")
    func sr_9c0095a9_ak_tdzz_bodyweightPlusPlannedDayHasNoActual() throws {
        let store = try makeStore()
        let pullUp = makeExercise("Pull-Up", store: store, loaded: .bodyweightPlus)
        let day = makeDay(store, cycle: store.cycle1)
        plan(pullUp, sets: 3, reps: 8, rpe: 8, day: day, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: pullUp.id, allMetrics: [pullUp], snapshots: []
        ).first)
        #expect(point.plannedWeight == 0)
        #expect(point.actualWeight == nil)
    }

    @Test("a bodyweight + weight exercise never carries a working or estimated 1RM, even as a main lift")
    func sr_9c0095a9_ak_tdzz_bodyweightPlusHasNoOneRMRead() throws {
        let store = try makeStore()
        let pullUp = makeExercise("Pull-Up", store: store, kind: .mainLift, loaded: .bodyweightPlus)
        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [pullUp.id: 50]
        snapshot.profile = store.profile
        store.context.insert(snapshot)
        let day = makeDay(store, cycle: store.cycle1, status: .completed)
        let slot = plan(pullUp, sets: 3, reps: 8, rpe: 8, day: day, store: store)
        logSet(slot, index: 0, reps: 8, weight: 40, rpe: 8, store: store)

        let point = try #require(LiftProgression.points(
            in: store.block, exerciseID: pullUp.id, allMetrics: [pullUp], snapshots: [snapshot]
        ).first)
        #expect(point.workingOneRM == nil)
        #expect(point.estimatedOneRM == nil)
        #expect(!point.isRecord)
        #expect(point.actualWeight == 40)
    }
}
