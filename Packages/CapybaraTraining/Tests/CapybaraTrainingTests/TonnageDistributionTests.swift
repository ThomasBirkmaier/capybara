import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The tonnage sheet's engine: planned tonnage per exercise (1RM range midpoint vs. manual
/// set weight), the weighted muscle-group split, the unassigned bucket and the sankey links.
@Suite("TonnageDistribution")
@MainActor
struct TonnageDistributionTests {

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
        _ name: String, shares: [MuscleGroup: Double], store: Store,
        isMainLift: Bool = false, kind: ExerciseKind? = nil, strain: Double? = nil,
        target: SetTarget = .reps, loaded: SetLoad = .loaded
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind ?? (isMainLift ? .mainLift : .accessory)
        metric.strainFactor = strain
        metric.target = target
        metric.load = loaded
        metric.muscleShares = shares
        metric.profile = store.profile
        store.context.insert(metric)
        return metric
    }

    private func makeDay(_ store: Store, date: Date = Date()) -> TrainingDay {
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block
        store.context.insert(cycle)
        let day = TrainingDay(); day.date = date; day.cycle = cycle
        store.context.insert(day)
        return day
    }

    @discardableResult
    private func plan(
        _ metric: Exercise, sets: Int, reps: Int, rpe: Double = 8,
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

    // MARK: - muscleShares accessor

    @Test("muscleShares round-trips and preserves unknown raw keys")
    func sr_30bd34a2_ak_w843_sharesAccessor() throws {
        let store = try makeStore()
        let metric = makeExercise("Squat", shares: [:], store: store)

        metric.muscleShares = [.quads: 0.75, .lowerBackErectors: 0.25]
        #expect(metric.muscleShares == [.quads: 0.75, .lowerBackErectors: 0.25])

        // A newer file may carry groups this build doesn't know: kept on disk, skipped typed.
        metric.muscleSharesBySlug = ["quads": 0.5, "future_group": 0.5]
        #expect(metric.muscleShares == [.quads: 0.5])
        #expect(metric.muscleSharesBySlug["future_group"] == 0.5)

        // Cleared shares collapse to nil storage; non-positive entries are dropped.
        metric.muscleSharesBySlug = ["quads": 0]
        #expect(metric.muscleSharesData == nil)
    }

    // MARK: - Planned tonnage

    @Test("manual set weight: tonnage = Σ reps × weight; log-only extras contribute nothing")
    func sr_30bd34a2_ak_shjw_manualTonnage() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", shares: [.biceps: 1], store: store)
        let day = makeDay(store)
        plan(curls, sets: 3, reps: 12, weight: 20, day: day, store: store)
        plan(curls, sets: 0, reps: 0, day: day, store: store) // gym-added extra, no plan

        let tonnage = TonnageDistribution.plannedTonnage(
            try #require(day.sortedExercises.first), on: day.date,
            allMetrics: [curls], snapshots: []
        )
        #expect(tonnage == 3 * 12 * 20)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [curls], snapshots: []
        )
        #expect(result.total == 720)
    }

    @Test("main lift: tonnage uses the 1RM range midpoint per set row")
    func sr_30bd34a2_ak_shjw_oneRMTonnage() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, isMainLift: true)
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSince1970: 0)
        snapshot.oneRepMaxes = [squat.id: 140]
        snapshot.profile = store.profile
        store.context.insert(snapshot)

        let day = makeDay(store)
        plan(squat, sets: 3, reps: 8, rpe: 8, day: day, store: store)

        // Each row after the ones before it (issue #1091): later rows are lighter.
        let mids = try (0..<3).map {
            try #require(WeightSuggestion.range(oneRM: 140, reps: 8, targetRPE: 8, priorSets: $0)).mid
        }
        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat], snapshots: [snapshot]
        )
        #expect(result.total == mids.reduce(0.0) { $0 + 8 * $1 })
    }

    // MARK: - Weighted split

    @Test("weighted shares split an exercise across groups; groups sort heaviest-first")
    func sr_30bd34a2_ak_w843_weightedSplit() throws {
        let store = try makeStore()
        // Low-bar squat: 75 % quads, 25 % back — the user's headline case.
        let squat = makeExercise("Low-Bar Squat", shares: [.quads: 0.75, .latsUpperBack: 0.25], store: store)
        let bench = makeExercise("Bench", shares: [.chest: 1], store: store)
        let day = makeDay(store)
        plan(squat, sets: 4, reps: 5, weight: 100, day: day, store: store)  // 2000 kg
        plan(bench, sets: 4, reps: 5, weight: 50, day: day, store: store)   // 1000 kg

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, bench], snapshots: []
        )
        #expect(result.total == 3000)
        #expect(result.groups.map(\.group) == [.quads, .chest, .latsUpperBack])
        #expect(result.groups.map(\.tonnage) == [1500, 1000, 500])
        #expect(abs(result.groups[0].share - 0.5) < 0.0001)

        // The squat sits under its dominant group (quads) and links into quads AND back.
        let squatSlice = try #require(result.exercises.first { $0.name == "Low-Bar Squat" })
        #expect(result.groups[squatSlice.groupIndex].group == .quads)
        let squatIndex = try #require(result.exercises.firstIndex(of: squatSlice))
        let squatLinks = result.links.filter { $0.exerciseIndex == squatIndex }
        #expect(squatLinks.count == 2)
        #expect(squatLinks.map(\.tonnage).sorted() == [500, 1500])
    }

    @Test("shares that don't sum to 1 are normalized")
    func sr_30bd34a2_ak_w843_normalization() throws {
        let store = try makeStore()
        let deadlift = makeExercise("Deadlift", shares: [.latsUpperBack: 3, .quads: 1], store: store)
        let day = makeDay(store)
        plan(deadlift, sets: 2, reps: 5, weight: 100, day: day, store: store) // 1000 kg

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [deadlift], snapshots: []
        )
        #expect(result.groups.map(\.group) == [.latsUpperBack, .quads])
        #expect(result.groups.map(\.tonnage) == [750, 250])
    }

    @Test("exercises without shares land in the trailing unassigned bucket")
    func sr_30bd34a2_ak_w843_unassignedBucket() throws {
        let store = try makeStore()
        let rows = makeExercise("Rows", shares: [.latsUpperBack: 1], store: store)
        let mystery = makeExercise("Farmer's Walk", shares: [:], store: store)
        let day = makeDay(store)
        plan(rows, sets: 3, reps: 10, weight: 60, day: day, store: store)      // 1800 kg
        plan(mystery, sets: 5, reps: 20, weight: 40, day: day, store: store)   // 4000 kg

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [rows, mystery], snapshots: []
        )
        // Heavier, but the nil bucket still sorts last.
        #expect(result.groups.map(\.group) == [.latsUpperBack, nil])
        #expect(result.groups.map(\.tonnage) == [1800, 4000])
    }

    @Test("substituted exercises count for the logged exercise's groups")
    func sr_30bd34a2_ak_rj9g_substitutionUsesEffectiveExercise() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let legPress = makeExercise("Leg Press", shares: [.glutes: 1], store: store)
        let day = makeDay(store)
        let slot = plan(squat, sets: 3, reps: 10, weight: 100, day: day, store: store)
        slot.loggedExercise = legPress

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, legPress], snapshots: []
        )
        #expect(result.groups.map(\.group) == [.glutes])
        #expect(result.exercises.map(\.name) == ["Leg Press"])
    }

    @Test("no planned volume ⇒ empty result")
    func sr_30bd34a2_ak_shjw_emptyResult() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let result = TonnageDistribution.distribution(days: [day], allMetrics: [], snapshots: [])
        #expect(result == .empty)
    }

    @Test("multi-day aggregation merges the same exercise across days")
    func sr_30bd34a2_ak_w843_multiDay() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", shares: [.chest: 0.8, .biceps: 0.2], store: store)
        let dayOne = makeDay(store)
        let dayTwo = makeDay(store)
        plan(bench, sets: 3, reps: 10, weight: 80, day: dayOne, store: store)  // 2400 kg
        plan(bench, sets: 3, reps: 10, weight: 80, day: dayTwo, store: store)  // 2400 kg

        let result = TonnageDistribution.distribution(
            days: [dayOne, dayTwo], allMetrics: [bench], snapshots: []
        )
        #expect(result.exercises.count == 1)
        #expect(result.exercises.first?.tonnage == 4800)
        #expect(result.groups.map(\.tonnage) == [3840, 960])
    }

    @Test("two days straddling a 1RM change each resolve their own governing snapshot")
    func sr_30bd34a2_ak_shjw_perDaySnapshotResolution() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, isMainLift: true)

        let snapshotA = StrengthSnapshot()
        snapshotA.effectiveDate = Date(timeIntervalSince1970: 0)
        snapshotA.oneRepMaxes = [squat.id: 100]
        snapshotA.profile = store.profile
        store.context.insert(snapshotA)

        let snapshotB = StrengthSnapshot()
        snapshotB.effectiveDate = Date(timeIntervalSince1970: 10 * 86_400)
        snapshotB.oneRepMaxes = [squat.id: 200]
        snapshotB.profile = store.profile
        store.context.insert(snapshotB)

        // dayOne predates snapshot B → governed by A (100 kg); dayTwo postdates B → governed by
        // B (200 kg). Pins that the snapshot is resolved per day, not once for the whole batch.
        let dayOne = makeDay(store, date: Date(timeIntervalSince1970: 5 * 86_400))
        let dayTwo = makeDay(store, date: Date(timeIntervalSince1970: 15 * 86_400))
        plan(squat, sets: 1, reps: 5, rpe: 8, day: dayOne, store: store)
        plan(squat, sets: 1, reps: 5, rpe: 8, day: dayTwo, store: store)

        let midA = try #require(WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8)).mid
        let midB = try #require(WeightSuggestion.range(oneRM: 200, reps: 5, targetRPE: 8)).mid

        let result = TonnageDistribution.distribution(
            days: [dayOne, dayTwo], allMetrics: [squat], snapshots: [snapshotA, snapshotB]
        )
        #expect(result.total == 5 * midA + 5 * midB)
    }

    // MARK: - Non-loaded exercise exclusion

    @discardableResult
    private func logSet(
        _ exercise: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0,
        durationSeconds: Double? = nil, store: Store
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.durationSeconds = durationSeconds
        set.completedAt = Date()
        set.exercise = exercise
        store.context.insert(set)
        return set
    }

    @Test(".time exercise contributes 0 planned tonnage and is absent from the distribution")
    func sr_30bd34a2_ak_bfv8_timeExerciseExcludedFromDistribution() throws {
        let store = try makeStore()
        let plank = makeExercise("Plank", shares: [.core: 1], store: store, target: .time, loaded: .bodyweight)
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let day = makeDay(store)
        let plankExercise = plan(plank, sets: 3, reps: 0, day: day, store: store)
        plankExercise.plannedDurationManual = 45
        plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store) // 1500 kg

        let plankTonnage = TonnageDistribution.plannedTonnage(
            plankExercise, on: day.date, allMetrics: [plank, squat], snapshots: []
        )
        #expect(plankTonnage == 0)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [plank, squat], snapshots: []
        )
        #expect(result.total == 1500)
        #expect(result.exercises.map(\.name) == ["Squat"])
        #expect(!result.groups.contains { $0.group == .core })
        #expect(result.links.allSatisfy { result.exercises[$0.exerciseIndex].name != "Plank" })
    }

    @Test("bodyweight reps: 0 tonnage, no tonnage links, no muscle group — but present via strain")
    func sr_30bd34a2_ak_bfv8_repsExerciseExcludedFromTonnageButPresentViaStrain() throws {
        let store = try makeStore()
        // A bodyweight accessory bears CNS strain (issue #217) but no tonnage: it joins the
        // distribution through its right-hand strain flow, with no left tonnage ribbon.
        let pushUp = makeExercise("Push-Up", shares: [.chest: 1], store: store, strain: 0.3, loaded: .bodyweight)
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, strain: 0.9)
        let day = makeDay(store)
        let pushUpExercise = plan(pushUp, sets: 3, reps: 15, day: day, store: store)
        plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store) // 1500 kg

        let pushUpTonnage = TonnageDistribution.plannedTonnage(
            pushUpExercise, on: day.date, allMetrics: [pushUp, squat], snapshots: []
        )
        #expect(pushUpTonnage == 0)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [pushUp, squat], snapshots: []
        )
        // Tonnage totals and the muscle-group column stay tonnage-only: the push-up adds neither.
        #expect(result.total == 1500)
        #expect(!result.groups.contains { $0.group == .chest })

        // But the push-up is now in the exercise column: zero tonnage, positive strain, no left
        // tonnage ribbon.
        let pushUpSlice = try #require(result.exercises.first { $0.name == "Push-Up" })
        #expect(pushUpSlice.tonnage == 0)
        #expect(pushUpSlice.strain > 0)
        #expect(result.links.allSatisfy { result.exercises[$0.exerciseIndex].name != "Push-Up" })

        // The strain node collects both exercises.
        let expected = 3 * Strain.setStrain(factor: 0.3, reps: 15, rpe: 8)
            + 3 * Strain.setStrain(factor: 0.9, reps: 5, rpe: 8)
        #expect(abs(result.strainTotal - expected) < 0.0001)
    }

    @Test("logged .time/.reps exercises: tonnage 0, heaviestWeight nil, excluded from loggedTonnage")
    func sr_30bd34a2_ak_bfv8_loggedNonLoadExercisesExcludedFromLoggedTonnage() throws {
        let store = try makeStore()
        let plank = makeExercise("Plank", shares: [.core: 1], store: store, target: .time, loaded: .bodyweight)
        let pushUp = makeExercise("Push-Up", shares: [.chest: 1], store: store, loaded: .bodyweight)
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let day = makeDay(store)

        let plankExercise = plan(plank, sets: 1, reps: 0, day: day, store: store)
        logSet(plankExercise, index: 0, durationSeconds: 45, store: store)

        let pushUpExercise = plan(pushUp, sets: 1, reps: 15, day: day, store: store)
        logSet(pushUpExercise, index: 0, reps: 15, store: store)

        let squatExercise = plan(squat, sets: 1, reps: 5, weight: 100, day: day, store: store)
        logSet(squatExercise, index: 0, reps: 5, weight: 100, store: store)

        #expect(plankExercise.tonnage == 0)
        #expect(plankExercise.heaviestWeight == nil)
        #expect(pushUpExercise.tonnage == 0)
        #expect(pushUpExercise.heaviestWeight == nil)

        #expect(day.loggedTonnage == 500) // only the squat's 1 × 5 × 100
    }

    // MARK: - CNS strain (issue #217)

    @Test("planned strain accumulates per exercise across days; strainTotal sums the exercises")
    func sr_0606ef30_ak_g812_strainAccumulatesAcrossDays() throws {
        let store = try makeStore()
        let row = makeExercise("Barbell Row", shares: [.latsUpperBack: 1], store: store, strain: 0.7)
        let dayOne = makeDay(store)
        let dayTwo = makeDay(store)
        plan(row, sets: 3, reps: 5, rpe: 8, weight: 60, day: dayOne, store: store)
        plan(row, sets: 3, reps: 5, rpe: 8, weight: 60, day: dayTwo, store: store)

        let result = TonnageDistribution.distribution(
            days: [dayOne, dayTwo], allMetrics: [row], snapshots: []
        )
        let perExercise = 6 * Strain.setStrain(factor: 0.7, reps: 5, rpe: 8)
        let slice = try #require(result.exercises.first { $0.name == "Barbell Row" })
        #expect(abs(slice.strain - perExercise) < 0.0001)
        #expect(abs(result.strainTotal - perExercise) < 0.0001)
    }

    @Test("a strain-only exercise whose muscle group has no tonnage stacks under the No-group bucket")
    func sr_0606ef30_ak_g812_strainOnlyExerciseWithoutTonnageGroupStacksUnassigned() throws {
        let store = try makeStore()
        // Squat is the only tonnage (quads); the ab-wheel bears strain only and its group (core)
        // has no loaded work — it must not be mis-stacked under the quads card.
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, strain: 0.9)
        let abWheel = makeExercise("Ab Wheel", shares: [.core: 1], store: store, strain: 0.4, loaded: .bodyweight)
        let day = makeDay(store)
        plan(squat, sets: 3, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        plan(abWheel, sets: 3, reps: 10, rpe: 8, day: day, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, abWheel], snapshots: []
        )
        // A trailing "No group" bucket is added for the orphan; quads still leads.
        #expect(result.groups.map(\.group) == [.quads, nil])
        let abSlice = try #require(result.exercises.first { $0.name == "Ab Wheel" })
        #expect(result.groups[abSlice.groupIndex].group == nil)
        #expect(abSlice.tonnage == 0)
        #expect(abSlice.strain > 0)
        let squatSlice = try #require(result.exercises.first { $0.name == "Squat" })
        #expect(result.groups[squatSlice.groupIndex].group == .quads)
        // The orphan has no tonnage ribbon, only its right-hand strain flow.
        #expect(result.links.allSatisfy { result.exercises[$0.exerciseIndex].name != "Ab Wheel" })
    }

    @Test(".time targets and movement kinds contribute no strain and stay out of the strain node")
    func sr_0606ef30_ak_wccn_timeAndMovementContributeNoStrain() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, strain: 0.9)
        // .time bearer (would-be strain factor ignored for a hold) and a movement kind: neither
        // tonnage nor strain, so both drop out entirely.
        let plank = makeExercise(
            "Plank", shares: [.core: 1], store: store, strain: 0.2, target: .time, loaded: .bodyweight
        )
        let stretch = makeExercise(
            "Hamstring Stretch", shares: [.hamstrings: 1], store: store, kind: .stretch, loaded: .bodyweight
        )
        let day = makeDay(store)
        plan(squat, sets: 3, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        let plankExercise = plan(plank, sets: 3, reps: 0, day: day, store: store)
        plankExercise.plannedDurationManual = 45
        plan(stretch, sets: 3, reps: 30, rpe: 5, day: day, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, plank, stretch], snapshots: []
        )
        #expect(result.exercises.map(\.name) == ["Squat"])
        #expect(abs(result.strainTotal - 3 * Strain.setStrain(factor: 0.9, reps: 5, rpe: 8)) < 0.0001)
    }

    @Test("loaded warm-up: tonnage but no strain — a left ribbon with no strain flow, no strain node")
    func sr_0606ef30_ak_wccn_loadedWarmUpBearsTonnageWithoutStrain() throws {
        let store = try makeStore()
        // The reverse asymmetry: a loaded exercise whose kind bears no strain (warm-up) has tonnage
        // and a left ribbon, yet no right-hand strain flow — so strainTotal is 0 (no strain node).
        let warmUp = makeExercise(
            "Warm-Up Squat", shares: [.quads: 1], store: store, kind: .warmUp
        )
        let day = makeDay(store)
        plan(warmUp, sets: 2, reps: 5, weight: 100, day: day, store: store) // 1000 kg

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [warmUp], snapshots: []
        )
        #expect(result.total == 1000)
        let slice = try #require(result.exercises.first { $0.name == "Warm-Up Squat" })
        #expect(slice.tonnage == 1000)
        #expect(slice.strain == 0)
        #expect(result.strainTotal == 0)
        #expect(!result.links.isEmpty) // still has its left tonnage ribbon
    }

    @Test("empty input carries no strain: Result.empty has strainTotal 0")
    func sr_0606ef30_ak_wccn_emptyResultHasNoStrain() throws {
        let store = try makeStore()
        let day = makeDay(store)
        let result = TonnageDistribution.distribution(days: [day], allMetrics: [], snapshots: [])
        #expect(result == .empty)
        #expect(result.strainTotal == 0)
    }

    @Test("a day whose exercises are ALL strain-only still yields a populated result (issue #316)")
    func sr_0606ef30_ak_g812_allStrainOnlyDayIsNotEmpty() throws {
        let store = try makeStore()
        // Neither exercise on this day bears any tonnage (both bodyweight) — only strain. The
        // total-tonnage-only early-out must not discard a fully populated strainByMetric.
        let pushUp = makeExercise("Push-Up", shares: [.chest: 1], store: store, strain: 0.3, loaded: .bodyweight)
        let pullUp = makeExercise(
            "Pull-Up", shares: [.latsUpperBack: 1], store: store, strain: 0.5, loaded: .bodyweight
        )
        let day = makeDay(store)
        plan(pushUp, sets: 3, reps: 15, day: day, store: store)
        plan(pullUp, sets: 3, reps: 8, day: day, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [pushUp, pullUp], snapshots: []
        )
        #expect(result != .empty)
        #expect(result.total == 0)
        #expect(result.strainTotal > 0)
        #expect(result.exercises.count == 2)
        #expect(result.exercises.allSatisfy { $0.tonnage == 0 })
        #expect(result.exercises.allSatisfy { $0.strain > 0 })
    }

    // MARK: - Actual values (issue #256)

    @Test("actual mode sums performed sets only; a weight-0 (skipped) row contributes nothing")
    func sr_30bd34a2_ak_rj9g_actualModeSumsPerformedSetsOnly() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let day = makeDay(store)
        let squatExercise = plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store)
        logSet(squatExercise, index: 0, reps: 5, weight: 90, store: store)
        logSet(squatExercise, index: 1, reps: 5, weight: 95, store: store)
        logSet(squatExercise, index: 2, reps: 0, weight: 0, store: store) // skipped, contributes nothing

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat], snapshots: [], values: .actual
        )
        #expect(result.total == Double(5 * 90 + 5 * 95))
        #expect(result.exercises.map(\.tonnage) == [Double(5 * 90 + 5 * 95)])
    }

    @Test("extra logged sets beyond plannedSets count toward actual tonnage")
    func sr_30bd34a2_ak_rj9g_actualModeCountsExtraLoggedSets() throws {
        let store = try makeStore()
        let bench = makeExercise("Bench", shares: [.chest: 1], store: store)
        let day = makeDay(store)
        let benchExercise = plan(bench, sets: 1, reps: 5, weight: 60, day: day, store: store)
        logSet(benchExercise, index: 0, reps: 5, weight: 60, store: store)
        logSet(benchExercise, index: 1, reps: 5, weight: 60, store: store) // gym-added extra set

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [bench], snapshots: [], values: .actual
        )
        #expect(result.total == Double(2 * 5 * 60))
    }

    @Test("a substituted slot attributes its actual tonnage to the logged exercise's groups")
    func sr_30bd34a2_ak_rj9g_actualModeSubstitutionUsesLoggedExercise() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let legPress = makeExercise("Leg Press", shares: [.glutes: 1], store: store)
        let day = makeDay(store)
        let slot = plan(squat, sets: 3, reps: 10, weight: 100, day: day, store: store)
        slot.loggedExercise = legPress
        logSet(slot, index: 0, reps: 10, weight: 120, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, legPress], snapshots: [], values: .actual
        )
        #expect(result.groups.map(\.group) == [.glutes])
        #expect(result.exercises.map(\.name) == ["Leg Press"])
        #expect(result.total == Double(10 * 120))
    }

    @Test("actual mode carries no strain: strainTotal is 0 even when planned strain exists")
    func sr_0606ef30_ak_wccn_actualModeHasNoStrain() throws {
        let store = try makeStore()
        // Squat bears both tonnage and (planned) strain; the push-up is strain-only in planned
        // mode (bodyweight) — in actual mode it must be entirely absent, since it has no tonnage
        // and actual mode computes no strain at all.
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, strain: 0.9)
        let pushUp = makeExercise("Push-Up", shares: [.chest: 1], store: store, strain: 0.3, loaded: .bodyweight)
        let day = makeDay(store)
        let squatExercise = plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store)
        logSet(squatExercise, index: 0, reps: 5, weight: 100, store: store)
        plan(pushUp, sets: 3, reps: 15, day: day, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, pushUp], snapshots: [], values: .actual
        )
        #expect(result.strainTotal == 0)
        #expect(result.exercises.map(\.name) == ["Squat"])
        #expect(result.exercises.allSatisfy { $0.strain == 0 })
    }

    @Test("a non-loaded exercise with logged rows contributes nothing in actual mode")
    func sr_30bd34a2_ak_rj9g_actualModeExcludesNonLoadedExercise() throws {
        let store = try makeStore()
        let pushUp = makeExercise("Push-Up", shares: [.chest: 1], store: store, loaded: .bodyweight)
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let day = makeDay(store)
        let pushUpExercise = plan(pushUp, sets: 1, reps: 15, day: day, store: store)
        logSet(pushUpExercise, index: 0, reps: 15, store: store)
        let squatExercise = plan(squat, sets: 1, reps: 5, weight: 100, day: day, store: store)
        logSet(squatExercise, index: 0, reps: 5, weight: 100, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [pushUp, squat], snapshots: [], values: .actual
        )
        #expect(result.exercises.map(\.name) == ["Squat"])
        #expect(result.total == Double(5 * 100))
    }

    @Test("default parameter regression guard: omitting values returns the planned result")
    func sr_30bd34a2_ak_shjw_defaultParameterStaysPlanned() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let day = makeDay(store)
        let squatExercise = plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store)
        logSet(squatExercise, index: 0, reps: 5, weight: 80, store: store) // differs from the plan

        let implicit = TonnageDistribution.distribution(days: [day], allMetrics: [squat], snapshots: [])
        let explicitPlanned = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat], snapshots: [], values: .planned
        )
        #expect(implicit == explicitPlanned)
        #expect(implicit.total == Double(3 * 5 * 100)) // planned, not the logged 80 kg
    }

    @Test("actual mode with no logs at all ⇒ empty result")
    func sr_30bd34a2_ak_rj9g_actualModeEmptyWithoutLogs() throws {
        let store = try makeStore()
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store)
        let day = makeDay(store)
        plan(squat, sets: 3, reps: 5, weight: 100, day: day, store: store) // planned only, never logged

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat], snapshots: [], values: .actual
        )
        #expect(result == .empty)
    }

    // MARK: - Hard sets per muscle and week (issue #506)

    private func makeCycle(_ store: Store, block: TrainingBlock, order: Int) -> TrainingCycle {
        let cycle = TrainingCycle(); cycle.block = block; cycle.sortOrder = order
        store.context.insert(cycle)
        return cycle
    }

    private func makeDay(
        _ store: Store, cycle: TrainingCycle, status: TrainingDayStatus = .planned
    ) -> TrainingDay {
        let day = TrainingDay(); day.date = Date(); day.cycle = cycle; day.status = status
        store.context.insert(day)
        return day
    }

    private func logHardSet(
        _ exercise: PlannedExercise, index: Int, reps: Int = 8, weight: Double = 0,
        rpe: Double?, durationSeconds: Double? = nil, store: Store
    ) {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = durationSeconds
        set.completedAt = Date()
        set.exercise = exercise
        store.context.insert(set)
    }

    @Test("planned hard sets: only rows at RPE ≥ 7 count, by the set credit per muscle, any load type")
    func sr_fddc4da2_ak_bgv4_plannedHardSetsByCredit() throws {
        let store = try makeStore()
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let week = makeCycle(store, block: block, order: 0)
        // Chest is the largest share, triceps at 35 % is direct too, shoulders at 20 % count half.
        let bench = makeExercise(
            "Bench", shares: [.chest: 0.45, .triceps: 0.35, .shoulders: 0.2], store: store
        )
        // Lats direct, biceps half, forearms under 15 % nothing.
        let pullUp = makeExercise(
            "Pull-Up", shares: [.latsUpperBack: 0.7, .biceps: 0.2, .forearms: 0.1], store: store, loaded: .bodyweight
        )
        let warmUp = makeExercise("Light Rows", shares: [.latsUpperBack: 1], store: store)
        let day = makeDay(store, cycle: week)
        plan(bench, sets: 3, reps: 5, rpe: 8, weight: 80, day: day, store: store)
        plan(pullUp, sets: 4, reps: 8, rpe: 7, day: day, store: store)
        plan(warmUp, sets: 3, reps: 12, rpe: 6, weight: 40, day: day, store: store) // not hard

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [bench, pullUp, warmUp], snapshots: [], measure: .hardSets
        )
        #expect(result.total == 7)
        #expect(result.strainTotal == 0)
        let byGroup = Dictionary(uniqueKeysWithValues: result.groups.map { ($0.group, $0.tonnage) })
        #expect(byGroup == [.chest: 3, .triceps: 3, .shoulders: 1.5, .latsUpperBack: 4, .biceps: 2])
        // Shares are parts of the groups' sum (13.5), so they still add up to 1.
        #expect(abs(result.groups.map(\.share).reduce(0, +) - 1) < 0.0001)
        #expect(abs((result.groups.first { $0.group == .latsUpperBack }?.share ?? 0) - 4 / 13.5) < 0.0001)
        #expect(!result.exercises.contains { $0.name == "Light Rows" })
        // The drill-down attributes each group's sets to the exercises that feed it.
        let shoulderIndex = try #require(result.groups.firstIndex { $0.group == .shoulders })
        let feeding = MuscleGroupBreakdown.contributions(in: result, groupIndex: shoulderIndex)
        #expect(feeding.map(\.name) == ["Bench"])
        #expect(feeding.first?.tonnage == 1.5)
    }

    @Test("a built-in counts its catalog's direct muscles fully, an exercise without shares goes to No group")
    func sr_fddc4da2_ak_bgv4_catalogDirectMusclesAndNoGroup() throws {
        let store = try makeStore()
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let week = makeCycle(store, block: block, order: 0)
        let squat = makeExercise(
            "Squat", shares: [.quads: 0.4, .glutes: 0.3, .lowerBackErectors: 0.15, .core: 0.15],
            store: store, isMainLift: true
        )
        squat.catalogKey = "capy.exercise.squat"
        let sled = makeExercise("Sled Push", shares: [:], store: store)
        let day = makeDay(store, cycle: week)
        plan(squat, sets: 2, reps: 5, rpe: 8, weight: 100, day: day, store: store)
        plan(sled, sets: 3, reps: 10, rpe: 8, weight: 60, day: day, store: store)

        let result = TonnageDistribution.distribution(
            days: [day], allMetrics: [squat, sled], snapshots: [], measure: .hardSets
        )
        let byGroup = Dictionary(uniqueKeysWithValues: result.groups.map { ($0.group, $0.tonnage) })
        // The catalog names quads and glutes direct, although glutes are not the largest share.
        #expect(byGroup == [.quads: 2, .glutes: 2, .lowerBackErectors: 1, .core: 1, nil: 3])
        #expect(result.groups.last?.group == nil)
    }

    @Test("hard sets are a weekly mean over the cycles in range")
    func sr_fddc4da2_ak_bgv4_hardSetsPerWeekMean() throws {
        let store = try makeStore()
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let squat = makeExercise("Squat", shares: [.quads: 1], store: store, isMainLift: true)
        let weekOne = makeCycle(store, block: block, order: 0)
        let weekTwo = makeCycle(store, block: block, order: 1)
        let dayA = makeDay(store, cycle: weekOne)
        let dayB = makeDay(store, cycle: weekOne)
        let dayC = makeDay(store, cycle: weekTwo)
        plan(squat, sets: 3, reps: 5, rpe: 8, weight: 100, day: dayA, store: store)
        plan(squat, sets: 3, reps: 5, rpe: 8, weight: 100, day: dayB, store: store)
        plan(squat, sets: 4, reps: 5, rpe: 8, weight: 100, day: dayC, store: store)

        let days = [dayA, dayB, dayC]
        #expect(TonnageDistribution.weekCount(days: days, values: .planned) == 2)
        let result = TonnageDistribution.distribution(
            days: days, allMetrics: [squat], snapshots: [], measure: .hardSets
        )
        #expect(result.total == 5) // (3 + 3 + 4) sets ÷ 2 weeks
    }

    @Test("actual hard sets: logged RPE ≥ 7, or the planned RPE without a logged one; weeks = trained weeks")
    func sr_fddc4da2_ak_hdxs_actualHardSets() throws {
        let store = try makeStore()
        let block = TrainingBlock(); block.profile = store.profile
        store.context.insert(block)
        let dip = makeExercise("Dips", shares: [.chest: 0.5, .triceps: 0.5], store: store, loaded: .bodyweightPlus)
        let plank = makeExercise("Plank", shares: [.core: 1], store: store, target: .time, loaded: .bodyweight)
        let weekOne = makeCycle(store, block: block, order: 0)
        let weekTwo = makeCycle(store, block: block, order: 1)
        let done = makeDay(store, cycle: weekOne, status: .completed)
        let upcoming = makeDay(store, cycle: weekTwo) // not trained yet: not a week of the mean
        let dipSlot = plan(dip, sets: 3, reps: 8, rpe: 8, day: done, store: store)
        logHardSet(dipSlot, index: 0, weight: 10, rpe: 8, store: store)   // hard
        logHardSet(dipSlot, index: 1, weight: 0, rpe: 6.5, store: store)  // logged easy: not hard
        logHardSet(dipSlot, index: 2, weight: 0, rpe: nil, store: store)  // planned RPE 8: hard
        logHardSet(dipSlot, index: 3, weight: 0, rpe: nil, store: store)  // extra set, base plan RPE 8: hard
        let plankSlot = plan(plank, sets: 1, reps: 0, rpe: 7, day: done, store: store)
        logHardSet(plankSlot, index: 0, reps: 0, rpe: nil, durationSeconds: 60, store: store)
        let running = plan(dip, sets: 3, reps: 8, rpe: 8, day: upcoming, store: store)
        // A session in progress (day still .planned) must not pile onto the trained weeks.
        logHardSet(running, index: 0, weight: 10, rpe: 9, store: store)

        let days = [done, upcoming]
        #expect(TonnageDistribution.weekCount(days: days, values: .actual) == 1)
        let result = TonnageDistribution.distribution(
            days: days, allMetrics: [dip, plank], snapshots: [], values: .actual, measure: .hardSets
        )
        #expect(result.total == 4) // 3 dip sets + 1 plank hold
        let byGroup = Dictionary(uniqueKeysWithValues: result.groups.map { ($0.group, $0.tonnage) })
        // Equal shares: both are direct muscles, so each dip set counts fully for both.
        #expect(byGroup[.chest] == 3)
        #expect(byGroup[.triceps] == 3)
        #expect(byGroup[.core] == 1)
    }

    @Test("tonnage stays the default measure")
    func sr_30bd34a2_ak_shjw_tonnageStaysDefault() throws {
        let store = try makeStore()
        let curls = makeExercise("Curls", shares: [.biceps: 1], store: store)
        let day = makeDay(store)
        plan(curls, sets: 3, reps: 10, rpe: 8, weight: 15, day: day, store: store)
        let result = TonnageDistribution.distribution(days: [day], allMetrics: [curls], snapshots: [])
        #expect(result.total == 450)
    }
}
