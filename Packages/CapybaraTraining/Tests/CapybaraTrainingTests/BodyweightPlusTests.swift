import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `SetLoad.bodyweightPlus` (issue #430): bodyweight work with an optional added weight. A set is
/// performed on reps (added weight 0 is fine), and the exercise stays out of everything keyed on
/// `Exercise.isLoaded` — tonnage, the muscle distribution, 1RM candidates/records and personal
/// bests.
@Suite("BodyweightPlus")
@MainActor
struct BodyweightPlusTests {

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let profile: AthleteProfile
        let metric: Exercise
        let day: TrainingDay
        let planned: PlannedExercise
        let snapshot: StrengthSnapshot

        func makeContext() -> SessionContext {
            SessionContext(
                context: context, allMetrics: [metric], snapshots: [snapshot],
                increment: 2.5, oneRMIncrement: WeightSuggestion.plateIncrement
            )
        }
    }

    /// One day with a single bodyweight + weight Pull-Up (2 sets of 8 @ RPE 8, +10 planned), an
    /// optional main-lift kind, and a snapshot carrying a 1RM for it.
    private func makeFixture(kind: ExerciseKind = .accessory) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)

        let metric = Exercise()
        metric.name = "Pull-Up"
        metric.kind = kind
        metric.load = .bodyweightPlus
        metric.profile = profile
        context.insert(metric)

        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [metric.id: 50]
        snapshot.profile = profile
        context.insert(snapshot)

        let block = TrainingBlock(); block.profile = profile; context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle; day.date = Date()
        context.insert(day)

        let planned = PlannedExercise()
        planned.exercise = metric
        planned.plannedSets = 2
        planned.plannedReps = 8
        planned.targetRPE = 8
        planned.plannedWeightManual = 10
        planned.day = day
        planned.sortOrder = 0
        context.insert(planned)

        try context.save()
        return Fixture(
            container: container, context: context, profile: profile, metric: metric,
            day: day, planned: planned, snapshot: snapshot
        )
    }

    @discardableResult
    private func logSet(
        _ fixture: Fixture, index: Int, reps: Int, weight: Double, rpe: Double? = 8
    ) -> LoggedSet {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.completedAt = Date()
        set.exercise = fixture.planned
        fixture.planned.loggedSets.append(set)
        fixture.context.insert(set)
        return set
    }

    // MARK: - Domain

    @Test("8 reps at +0 is a performed set — added weight 0 is allowed")
    func sr_d4780c52_ak_pvyq_repsWithoutAddedWeightIsPerformed() throws {
        let fixture = try makeFixture()
        let set = logSet(fixture, index: 0, reps: 8, weight: 0)
        #expect(!set.isSkipped)
        #expect(fixture.planned.performedSets.count == 1)
    }

    @Test("0 reps at +10 is skipped — reps, not weight, gate a bodyweight + weight set")
    func sr_d4780c52_ak_pvyq_addedWeightWithoutRepsIsSkipped() throws {
        let fixture = try makeFixture()
        let set = logSet(fixture, index: 0, reps: 0, weight: 10)
        #expect(set.isSkipped)
        #expect(fixture.planned.performedSets.isEmpty)
    }

    @Test("A bodyweight + weight exercise carries no tonnage or heaviest weight")
    func sr_d4780c52_ak_pvyq_noTonnageNoHeaviestWeight() throws {
        let fixture = try makeFixture()
        logSet(fixture, index: 0, reps: 8, weight: 10)
        logSet(fixture, index: 1, reps: 6, weight: 15)
        #expect(fixture.planned.tonnage == 0)
        #expect(fixture.planned.heaviestWeight == nil)
        #expect(fixture.day.loggedTonnage == 0)
    }

    @Test("Planned tonnage is 0 even with a manual added weight and a resolvable 1RM")
    func sr_7426cdff_ak_rq73_plannedTonnageIsZero() throws {
        let fixture = try makeFixture()
        let tonnage = TonnageDistribution.plannedTonnage(
            fixture.planned, allMetrics: [fixture.metric], snapshot: fixture.snapshot
        )
        #expect(tonnage == 0)
    }

    @Test("A bodyweight + weight exercise is never a 1RM tracking candidate")
    func sr_d4780c52_ak_pvyq_notAnOneRMCandidate() throws {
        let fixture = try makeFixture()
        #expect(OneRepMaxCandidates.promotable(from: [fixture.metric]).isEmpty)
    }

    @Test("A bodyweight + weight exercise has no personal-best history")
    func sr_d4780c52_ak_pvyq_noPersonalBestHistory() throws {
        let fixture = try makeFixture()
        logSet(fixture, index: 0, reps: 8, weight: 10)
        #expect(PersonalBest.history(for: fixture.metric).isEmpty)
    }

    // MARK: - Session log store

    @Test("materializeSets does not pre-fill reps — the new rows stay unperformed")
    func sr_d4780c52_ak_pvyq_materializeDoesNotPrefillReps() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        store.materializeSets(for: fixture.day, in: fixture.makeContext())
        let sets = fixture.planned.sortedLoggedSets
        #expect(sets.count == 2)
        #expect(sets.allSatisfy { $0.reps == 0 && $0.isSkipped })
    }

    @Test("Completing a set with an added weight stores it and counts the set as performed")
    func sr_d4780c52_ak_pvyq_completeStoresAddedWeight() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.planned.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 10, reps: 8, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.planned, day: fixture.day, in: ctx)

        #expect(set.weight == 10)
        #expect(set.reps == 8)
        #expect(!set.isSkipped)
        #expect(fixture.planned.performedSets.count == 1)
    }

    @Test("Completing a set with no weight value stores added weight 0 and is still performed")
    func sr_d4780c52_ak_pvyq_completeWithoutWeightStoresZero() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.planned.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: nil, reps: 8, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.planned, day: fixture.day, in: ctx)

        #expect(set.weight == 0)
        #expect(!set.isSkipped)
        #expect(fixture.planned.performedSets.count == 1)
    }

    @Test("A main-lift-kind bodyweight + weight exercise never yields a 1RM record")
    func sr_d4780c52_ak_pvyq_neverYieldsOneRepMaxRecord() throws {
        let fixture = try makeFixture(kind: .mainLift)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.planned.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 60, reps: 8, rpe: 8)
        let outcome = store.toggleCompleted(set, exercise: fixture.planned, day: fixture.day, in: ctx)
        #expect(outcome.newRecord == nil)
    }

    @Test("addSet after a completed +0 set inherits added weight 0, not nil")
    func sr_022ab33d_ak_h9pp_addSetInheritsZeroAddedWeight() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let last = try #require(fixture.planned.sortedLoggedSets.last)
        last.weight = 0
        last.reps = 8
        last.rpe = 8
        last.completedAt = Date()
        ctx.context.saveChanges()

        store.addSet(to: fixture.planned, day: fixture.day, in: ctx)

        let newSet = try #require(fixture.planned.sortedLoggedSets.last)
        let pending = try #require(store.model.pending[newSet.id])
        #expect(pending.weight == 0)
        #expect(pending.reps == 8)
        #expect(newSet.reps == 0)
    }

    // MARK: - Stale weights across load modes

    @Test("A live swap from a 60 kg loaded plan to bodyweight + weight seeds no added weight")
    func sr_e8619db6_ak_c35r_liveSwapFromLoadedPlanSeedsNoAddedWeight() throws {
        let fixture = try makeFixture()
        let pulldown = Exercise()
        pulldown.name = "Lat Pulldown"
        pulldown.kind = .accessory
        pulldown.load = .loaded
        pulldown.profile = fixture.profile
        fixture.context.insert(pulldown)
        fixture.planned.exercise = pulldown
        fixture.planned.plannedWeightManual = 60
        fixture.planned.loggedExercise = fixture.metric
        let store = SessionLogStore()
        store.materializeSets(for: fixture.day, in: fixture.makeContext())
        let set = try #require(fixture.planned.sortedLoggedSets.first)

        #expect(!fixture.planned.planWeightsApply)
        #expect(store.model.targetWeight(for: set, exercise: fixture.planned) == nil)
        let pending = store.model.pendingValues(for: set, exercise: fixture.planned, suggestion: nil)
        #expect(pending.weight == nil)
    }

    @Test("A plain bodyweight set never stores a hidden weight, even when one is pending")
    func sr_d4780c52_ak_tgbp_plainBodyweightStoresNoHiddenWeight() throws {
        let fixture = try makeFixture()
        fixture.metric.load = .bodyweight
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.planned.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 60, reps: 8, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.planned, day: fixture.day, in: ctx)

        #expect(set.weight == 0)
        #expect(set.reps == 8)
        #expect(!set.isSkipped)
    }

    @Test("clearPlannedWeights drops the base and every per-set weight but keeps reps and RPE")
    func sr_e8619db6_ak_c35r_clearPlannedWeightsKeepsRepsAndRPE() throws {
        let fixture = try makeFixture()
        fixture.planned.updateSetPlans([
            SetPlan(reps: 8, rpe: 8, weight: 60), SetPlan(reps: 6, rpe: 9, weight: 65)
        ])
        fixture.planned.plannedWeightManual = 60

        fixture.planned.clearPlannedWeights()

        #expect(fixture.planned.plannedWeightManual == nil)
        #expect(fixture.planned.resolvedSetPlans.map(\.weight) == [nil, nil])
        #expect(fixture.planned.resolvedSetPlans.map(\.reps) == [8, 6])
        #expect(fixture.planned.resolvedSetPlans.map(\.rpe) == [8, 9])
    }
}
