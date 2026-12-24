import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `SessionLogStore` — the SwiftData-mutation core of the live training session, extracted from
/// `TrainingSessionScreen` so it is unit-testable without a hosting view.
@Suite("SessionLogStore")
@MainActor
struct SessionLogStoreTests {

    private struct Fixture {
        let container: ModelContainer
        let context: ModelContext
        let profile: AthleteProfile
        let squat: Exercise
        let curl: Exercise
        let day: TrainingDay
        let squatExercise: PlannedExercise
        let curlExercise: PlannedExercise
        let snapshot: StrengthSnapshot

        func makeContext(
            increment: Double = 2.5, oneRMIncrement: Double = WeightSuggestion.plateIncrement
        ) -> SessionContext {
            SessionContext(
                context: context, allMetrics: [squat, curl], snapshots: [snapshot],
                increment: increment, oneRMIncrement: oneRMIncrement
            )
        }
    }

    /// One training day: a main-lift squat (3x5 @ RPE 8, 1RM 100) and an accessory curl
    /// (2x10, manual weight 20) — both planned, no sets materialized yet.
    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile(); profile.name = "Lifter"; context.insert(profile)

        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift
        squat.profile = profile; context.insert(squat)
        let curl = Exercise(); curl.name = "Curl"
        curl.profile = profile; context.insert(curl)

        let snapshot = StrengthSnapshot()
        snapshot.oneRepMaxes = [squat.id: 100]
        snapshot.profile = profile
        context.insert(snapshot)

        let block = TrainingBlock(); block.profile = profile; context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle; day.date = Date()
        context.insert(day)

        let squatExercise = PlannedExercise()
        squatExercise.exercise = squat
        squatExercise.plannedSets = 3
        squatExercise.plannedReps = 5
        squatExercise.targetRPE = 8
        squatExercise.day = day
        squatExercise.sortOrder = 0
        context.insert(squatExercise)

        let curlExercise = PlannedExercise()
        curlExercise.exercise = curl
        curlExercise.plannedSets = 2
        curlExercise.plannedReps = 10
        curlExercise.targetRPE = 8
        curlExercise.plannedWeightManual = 20
        curlExercise.day = day
        curlExercise.sortOrder = 1
        context.insert(curlExercise)

        try context.save()
        return Fixture(
            container: container, context: context, profile: profile, squat: squat, curl: curl,
            day: day, squatExercise: squatExercise, curlExercise: curlExercise, snapshot: snapshot
        )
    }

    /// Adds a non-loaded (bodyweight) exercise targeting `.reps` or `.time` to the fixture's
    /// day, planned for two sets, no rows materialized yet.
    private func addNonLoadExercise(
        _ target: SetTarget, to fixture: Fixture
    ) -> PlannedExercise {
        let metric = Exercise()
        metric.name = target == .time ? "Plank" : "Push-Up"
        metric.kind = .accessory
        metric.target = target
        metric.load = .bodyweight
        metric.profile = fixture.profile
        fixture.context.insert(metric)

        let planned = PlannedExercise()
        planned.exercise = metric
        planned.plannedSets = 2
        planned.plannedReps = target == .reps ? 15 : 0
        planned.targetRPE = 7
        planned.plannedDurationManual = target == .time ? 30 : nil
        planned.day = fixture.day
        planned.sortOrder = 2
        fixture.context.insert(planned)
        return planned
    }

    // MARK: - Materialize

    @Test("materializeSets creates one LoggedSet row per planned set and returns the first open exercise")
    func sr_d4780c52_ak_pbg9_materializeCreatesRows() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let firstOpen = store.materializeSets(for: fixture.day, in: fixture.makeContext())

        #expect(fixture.squatExercise.loggedSets.count == 3)
        #expect(fixture.curlExercise.loggedSets.count == 2)
        #expect(fixture.squatExercise.sortedLoggedSets.map(\.setIndex) == [0, 1, 2])
        #expect(firstOpen == fixture.squatExercise.id)
    }

    @Test("materializeSets is idempotent — a second call does not duplicate rows")
    func sr_d4780c52_ak_pbg9_materializeIsIdempotent() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        store.materializeSets(for: fixture.day, in: fixture.makeContext())
        store.materializeSets(for: fixture.day, in: fixture.makeContext())
        #expect(fixture.squatExercise.loggedSets.count == 3)
    }

    // MARK: - Complete

    @Test("toggleCompleted on an open set commits weight/reps/rpe and stamps completedAt")
    func sr_d4780c52_ak_dwrd_completeCommitsValues() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.curlExercise.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 22.5, reps: 10, rpe: 7.5)
        let outcome = store.toggleCompleted(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)

        #expect(set.weight == 22.5)
        #expect(set.reps == 10)
        #expect(set.rpe == 7.5)
        #expect(set.completedAt != nil)
        #expect(store.model.pending[set.id] == nil)
        #expect(!outcome.didReactivate)
    }

    @Test("Completing a main lift above the current 1RM by a plate step yields a newRecord")
    func sr_4a811513_ak_kkn4_completeAboveOneRMYieldsRecord() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 110 kg for 5 reps @ RPE 8 estimates well above the tracked 100 kg max.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 110, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        let record = try #require(outcome.newRecord)
        #expect(record.exerciseId == fixture.squat.id)
        #expect(record.currentValue == 100)
        #expect(record.newValue > 100)
        // Issue #356: the record carries the logged set's own values unchanged, for the
        // celebration's provenance line.
        #expect(record.sourceWeight == 110)
        #expect(record.sourceReps == 5)
        #expect(record.sourceRPE == 8)
    }

    @Test("Completing a main lift below the current 1RM yields no newRecord")
    func sr_4a811513_ak_kkn4_completeBelowOneRMYieldsNoRecord() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 80 kg for 5 reps @ RPE 8 is well under the tracked 100 kg max.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 80, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
    }

    @Test("An lb-flavored oneRMIncrement: an estimate clearing it by at least that much yields a newRecord rounded to that grid")
    func sr_4a811513_ak_kkn4_customOneRMIncrementAboveYieldsRoundedRecord() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let lbIncrement = 2.5 * UnitSystem.kilogramsPerPound
        let ctx = fixture.makeContext(oneRMIncrement: lbIncrement)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // weight/reps/rpe chosen so estimated() == 102 (RPE 10 @ 1 rep = 100% of 1RM), clearing
        // the tracked 100 kg max by more than the ~1.134 kg lb increment.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 102, reps: 1, rpe: 10)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        let record = try #require(outcome.newRecord)
        #expect(record.currentValue == 100)
        #expect(record.newValue == WeightSuggestion.rounded(102, to: lbIncrement))
        #expect(record.newValue > 100)
        // Issue #356: source values are the logged set's, unrounded.
        #expect(record.sourceWeight == 102)
        #expect(record.sourceReps == 1)
        #expect(record.sourceRPE == 10)
    }

    @Test("An lb-flavored oneRMIncrement: an estimate above current by less than the increment yields no newRecord")
    func sr_4a811513_ak_kkn4_customOneRMIncrementBelowYieldsNoRecord() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let lbIncrement = 2.5 * UnitSystem.kilogramsPerPound
        let ctx = fixture.makeContext(oneRMIncrement: lbIncrement)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // estimated() == 100.5 — clears the 100 kg max, but by less than the ~1.134 kg increment.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 100.5, reps: 1, rpe: 10)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
    }

    // MARK: - Issue #350: PR gate compares like with like (prescribed weight, not inverted estimate)

    @Test("A weight rounded up to the working-weight grid at the planned RPE is not a false PR (deadlift W1 field case)")
    func sr_4a811513_ak_gt9b_roundedUpToPrescribedWeightYieldsNoRecord() throws {
        let fixture = try makeFixture()
        fixture.snapshot.oneRepMaxes = [fixture.squat.id: 180]
        let store = SessionLogStore()
        let ctx = fixture.makeContext(increment: 2.5)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 180 × fraction(5 reps, RPE 7) = 180 × 0.786 = 141.48, rounded UP to the 2.5 kg grid ⇒
        // 142.5 — exactly the logged weight. Old code inverted 142.5 back through the far finer
        // 0.5 kg oneRMIncrement grid and saw a false ~1.3 kg "gain".
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 142.5, reps: 5, rpe: 7)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
    }

    @Test("A weight rounded up to the working-weight grid during a light deload is not a false PR (squat W6 field case)")
    func sr_4a811513_ak_gt9b_roundedUpDuringDeloadYieldsNoRecord() throws {
        let fixture = try makeFixture()
        fixture.snapshot.oneRepMaxes = [fixture.squat.id: 140]
        let store = SessionLogStore()
        let ctx = fixture.makeContext(increment: 2.5)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 140 × fraction(5 reps, RPE 6) = 140 × 0.762 = 106.68, rounded UP to the 2.5 kg grid ⇒
        // 107.5 — exactly the logged weight. This is the damaging case: a PR celebration during a
        // deliberately light deload week.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 107.5, reps: 5, rpe: 6)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
    }

    // MARK: - Issue #503: only sets at RPE ≥ 7 with at most 8 reps can be a record

    @Test("A set logged under RPE 7 never yields a newRecord, however far it clears the prescribed weight")
    func sr_4a811513_ak_hf9s_setBelowRPESevenYieldsNoRecord() throws {
        let fixture = try makeFixture()
        fixture.snapshot.oneRepMaxes = [fixture.squat.id: 180]
        let store = SessionLogStore()
        let ctx = fixture.makeContext(increment: 2.5)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 180 × fraction(5 reps, RPE 6) = 137.16 → prescribed 137.5. 142.5 kg at RPE 6 used to
        // celebrate; an RPE 6 read is too far from failure to move the max.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 142.5, reps: 5, rpe: 6)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
        // The prompt stays armed: a later qualifying set of the same exercise may still celebrate.
        let next = try #require(fixture.squatExercise.sortedLoggedSets.dropFirst().first)
        store.model.pending[next.id] = TrainingSessionModel.PendingSet(weight: 145, reps: 5, rpe: 7)
        let second = store.toggleCompleted(next, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        #expect(second.newRecord != nil)
    }

    @Test("A set of more than 8 reps never yields a newRecord")
    func sr_4a811513_ak_hf9s_setAboveEightRepsYieldsNoRecord() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 100 kg × 10 @ RPE 9 implies ~140 kg against the tracked 100 kg max, but 10 reps sit in
        // the extrapolated part of the RPE table.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 10, rpe: 9)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
    }

    @Test("A weight one grid step above the prescribed weight at the planned RPE yields a newRecord")
    func sr_4a811513_ak_gt9b_aboveGridStepOverPrescribedYieldsRecord() throws {
        let fixture = try makeFixture()
        fixture.snapshot.oneRepMaxes = [fixture.squat.id: 180]
        let store = SessionLogStore()
        let ctx = fixture.makeContext(increment: 2.5)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 180 × fraction(5 reps, RPE 7) = 141.48 → prescribed 142.5. 145 kg is one 2.5 kg grid
        // step above that suggestion.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 145, reps: 5, rpe: 7)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        let record = try #require(outcome.newRecord)
        // Issue #356: the provenance line reflects the logged set exactly.
        #expect(record.sourceWeight == 145)
        #expect(record.sourceReps == 5)
        #expect(record.sourceRPE == 7)
    }

    @Test("A weight rounded down to the working-weight grid stays silent (issue's own control case)")
    func sr_4a811513_ak_gt9b_roundedDownStaysSilent() throws {
        let fixture = try makeFixture()
        fixture.snapshot.oneRepMaxes = [fixture.squat.id: 140]
        let store = SessionLogStore()
        let ctx = fixture.makeContext(increment: 2.5)
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        // 140 × fraction(5 reps, RPE 7) = 140 × 0.786 = 110.04, rounded DOWN to the 2.5 kg grid ⇒
        // 110.0 — exactly the logged weight. Already correct pre-fix; pins the round-down
        // direction so it isn't regressed while fixing the round-up direction.
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 110, reps: 5, rpe: 7)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.newRecord == nil)
    }

    @Test("A second PR-worthy completion of the same exercise this session yields no second newRecord")
    func sr_4a811513_ak_gkzy_secondPRSameExerciseSuppressed() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let sets = fixture.squatExercise.sortedLoggedSets

        store.model.pending[sets[0].id] = TrainingSessionModel.PendingSet(weight: 110, reps: 5, rpe: 8)
        let first = store.toggleCompleted(sets[0], exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        let firstRecord = try #require(first.newRecord)
        // Issue #356: the provenance line reflects the logged set.
        #expect(firstRecord.sourceWeight == 110)
        #expect(firstRecord.sourceReps == 5)
        #expect(firstRecord.sourceRPE == 8)

        store.model.pending[sets[1].id] = TrainingSessionModel.PendingSet(weight: 115, reps: 5, rpe: 8)
        let second = store.toggleCompleted(sets[1], exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        #expect(second.newRecord == nil)
    }

    @Test("Reopening a declined-PR set and re-completing it re-arms 1RM detection for a second prompt")
    func sr_4a811513_ak_gkzy_reactivateRearmsOneRMDetectionAfterDecline() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 110, reps: 5, rpe: 8)
        let first = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        #expect(first.newRecord != nil)
        // The athlete declines — adoptRecord is never called, nothing else to do.

        let reactivated = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        #expect(reactivated.didReactivate)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 110, reps: 5, rpe: 8)
        let second = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        #expect(second.newRecord != nil)
    }

    @Test("adoptRecord writes the new 1RM into a snapshot")
    func sr_4a811513_ak_f04c_adoptRecordWritesSnapshot() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let pr = SessionLogStore.OneRepMaxPR(
            exerciseId: fixture.squat.id, exerciseName: fixture.squat.name,
            newValue: 110, currentValue: 100,
            sourceWeight: 110, sourceReps: 5, sourceRPE: 8
        )
        store.adoptRecord(pr, profile: fixture.profile, in: ctx)
        #expect(OneRepMax.effective(
            for: fixture.squat, allMetrics: [fixture.squat, fixture.curl],
            snapshot: PhysiologyResolver.snapshot(for: Date(), in: [fixture.snapshot])
        ) == 110)
        // Adopted from the celebration ⇒ tagged as a projection, not an entered/lifted value
        // (issue #215) — it still fully supersedes the prior tracked max above.
        #expect(fixture.snapshot.oneRMSources[fixture.squat.id] == .projected)
    }

    // MARK: - Delete / undo

    @Test("deleteSet removes the row and re-indexes the remaining sets 0..n-1")
    func sr_022ab33d_ak_hsv2_deleteReindexes() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let sets = fixture.squatExercise.sortedLoggedSets
        #expect(sets.count == 3)

        store.deleteSet(sets[1], exercise: fixture.squatExercise, in: ctx)

        let remaining = fixture.squatExercise.sortedLoggedSets
        #expect(remaining.count == 2)
        #expect(remaining.map(\.setIndex) == [0, 1])
    }

    @Test("undoDeleteSet restores the set at its original position with its pending values")
    func sr_022ab33d_ak_nzf7_undoRestoresOriginalPosition() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let sets = fixture.squatExercise.sortedLoggedSets
        let middle = sets[1]
        store.model.pending[middle.id] = TrainingSessionModel.PendingSet(weight: 95, reps: 5, rpe: 7.5)
        store.model.touched.insert(middle.id)

        store.deleteSet(middle, exercise: fixture.squatExercise, in: ctx)
        #expect(fixture.squatExercise.loggedSets.count == 2)

        store.undoDeleteSet(for: fixture.squatExercise, in: ctx)

        let restored = fixture.squatExercise.sortedLoggedSets
        #expect(restored.count == 3)
        #expect(restored.map(\.setIndex) == [0, 1, 2])
        let restoredMiddle = restored[1]
        let pending = try #require(store.model.pending[restoredMiddle.id])
        #expect(pending.weight == 95)
        #expect(pending.reps == 5)
        #expect(pending.rpe == 7.5)
        #expect(store.model.touched.contains(restoredMiddle.id))
    }

    // MARK: - Add set

    @Test("addSet inherits the previous (completed) set's values as pending")
    func sr_022ab33d_ak_h9pp_addSetInheritsValues() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let last = try #require(fixture.squatExercise.sortedLoggedSets.last)
        last.weight = 100
        last.reps = 5
        last.rpe = 8
        last.completedAt = Date()
        ctx.context.saveChanges()

        store.addSet(to: fixture.squatExercise, day: fixture.day, in: ctx)

        let sets = fixture.squatExercise.sortedLoggedSets
        #expect(sets.count == 4)
        let newSet = try #require(sets.last)
        #expect(newSet.setIndex == 3)
        let pending = try #require(store.model.pending[newSet.id])
        #expect(pending.weight == 100)
        #expect(pending.reps == 5)
        #expect(pending.rpe == 8)
        #expect(store.model.touched.contains(newSet.id))
    }

    @Test("addSet on a .reps-measured exercise does not pre-fill reps on the new row — it stays unperformed")
    func sr_022ab33d_ak_h9pp_addSetDoesNotPrefillRepsForRepsGatedExercise() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let last = try #require(exercise.sortedLoggedSets.last)
        last.reps = 15
        last.rpe = 7
        last.completedAt = Date()
        ctx.context.saveChanges()

        store.addSet(to: exercise, day: fixture.day, in: ctx)

        let newSet = try #require(exercise.sortedLoggedSets.last)
        #expect(newSet.reps == 0)
        #expect(newSet.isSkipped)
        #expect(!TrainingSessionModel.isCompleted(newSet))
        #expect(!exercise.performedSets.map(\.id).contains(newSet.id))
    }

    @Test("addSet on a .load-measured exercise still pre-fills reps on the new row")
    func sr_022ab33d_ak_h9pp_addSetStillPrefillsRepsForLoadMeasuredExercise() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let last = try #require(fixture.squatExercise.sortedLoggedSets.last)
        last.weight = 100
        last.reps = 5
        last.rpe = 8
        last.completedAt = Date()
        ctx.context.saveChanges()

        store.addSet(to: fixture.squatExercise, day: fixture.day, in: ctx)

        let newSet = try #require(fixture.squatExercise.sortedLoggedSets.last)
        #expect(newSet.reps == 5)
    }

    // MARK: - Substitution

    @Test("applySubstitution sets loggedExercise and effectiveExercise resolves to it")
    func sr_e8619db6_ak_w8qs_applySubstitutionSetsLoggedExerciseAndEffectiveResolvesToIt() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.applySubstitution(fixture.curl, to: fixture.squatExercise, in: ctx)

        #expect(fixture.squatExercise.loggedExercise?.id == fixture.curl.id)
        #expect(fixture.squatExercise.effectiveExercise?.id == fixture.curl.id)
    }

    @Test("applySubstitution back to the originally planned exercise resets loggedExercise to nil")
    func sr_e8619db6_ak_w8qs_applySubstitutionToOriginalPlannedResetsLoggedExerciseToNil() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.applySubstitution(fixture.curl, to: fixture.squatExercise, in: ctx)
        #expect(fixture.squatExercise.loggedExercise != nil)

        store.applySubstitution(fixture.squat, to: fixture.squatExercise, in: ctx)

        #expect(fixture.squatExercise.loggedExercise == nil)
        #expect(fixture.squatExercise.effectiveExercise?.id == fixture.squat.id)
    }

    @Test("Substituting in a .reps-measured exercise makes addSet skip rep pre-fill on the new row")
    func sr_e8619db6_ak_c35r_applySubstitutionToRepsExerciseMakesAddSetSkipRepPrefill() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let pushUp = Exercise(); pushUp.name = "Push-Up"; pushUp.kind = .accessory
        pushUp.target = .reps; pushUp.load = .bodyweight; pushUp.profile = fixture.profile
        fixture.context.insert(pushUp)

        store.materializeSets(for: fixture.day, in: ctx)
        store.applySubstitution(pushUp, to: fixture.squatExercise, in: ctx)
        // Issue #422: the rebuilt rows are open, not stale pre-filled squat rows.
        #expect(fixture.squatExercise.sortedLoggedSets.allSatisfy { !TrainingSessionModel.isCompleted($0) })
        let last = try #require(fixture.squatExercise.sortedLoggedSets.last)
        last.reps = 15
        last.rpe = 7
        last.completedAt = Date()
        ctx.context.saveChanges()

        store.addSet(to: fixture.squatExercise, day: fixture.day, in: ctx)

        let newSet = try #require(fixture.squatExercise.sortedLoggedSets.last)
        #expect(newSet.reps == 0)
        #expect(newSet.isSkipped)
        #expect(!TrainingSessionModel.isCompleted(newSet))
        #expect(!fixture.squatExercise.performedSets.map(\.id).contains(newSet.id))
    }

    // MARK: - Stopwatch banking (#509)

    @Test("A displaced day banks its time and resumes it at its next first set; nothing is counted twice")
    func sr_8951dff8_ak_v877_bankAndClaimDisplacedTime() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let now = Date()
        let state = ActiveWorkoutState(
            dayId: fixture.day.id, accumulated: 300, runningSince: now.addingTimeInterval(-60)
        )

        let banked = store.bankDisplacedStopwatch(state, onto: fixture.day, now: now, in: ctx)
        #expect(banked == 360)
        #expect(fixture.day.durationSeconds == 360)
        #expect(fixture.day.status == .planned)

        #expect(store.claimBankedDuration(of: fixture.day, in: ctx) == 360)
        #expect(fixture.day.durationSeconds == nil)
        #expect(store.claimBankedDuration(of: fixture.day, in: ctx) == nil)
    }

    @Test("Banking refuses a finished day or a state of another day")
    func sr_8951dff8_ak_v877_bankRefusesFinishedOrForeign() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let now = Date()
        let foreign = ActiveWorkoutState(dayId: UUID(), accumulated: 100, runningSince: nil)
        #expect(store.bankDisplacedStopwatch(foreign, onto: fixture.day, now: now, in: ctx) == nil)
        #expect(fixture.day.durationSeconds == nil)

        fixture.day.status = .completed
        fixture.day.durationSeconds = 1800
        let own = ActiveWorkoutState(dayId: fixture.day.id, accumulated: 100, runningSince: nil)
        #expect(store.bankDisplacedStopwatch(own, onto: fixture.day, now: now, in: ctx) == nil)
        #expect(fixture.day.durationSeconds == 1800)
        #expect(store.claimBankedDuration(of: fixture.day, in: ctx) == nil)
        #expect(fixture.day.durationSeconds == 1800)
    }

    // MARK: - Tap to log (#508)

    @Test("Tap-to-log applies to a set with a proposed weight; not without one, not to AMRAP or a hold")
    func sr_d4780c52_ak_vx0v_canQuickLogRules() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let curlSet = try #require(fixture.curlExercise.sortedLoggedSets.first)
        // Curl: manual weight 20 → the row proposes 20 × 10 @ 8.
        #expect(store.model.canQuickLog(curlSet, exercise: fixture.curlExercise, suggestion: nil))

        // Squat without a suggestion range: nothing to propose → the sheet opens instead.
        let squatSet = try #require(fixture.squatExercise.sortedLoggedSets.first)
        #expect(!store.model.canQuickLog(squatSet, exercise: fixture.squatExercise, suggestion: nil))
        let range = WeightSuggestion.Range(min: 75, mid: 77.5, max: 80)
        #expect(store.model.canQuickLog(squatSet, exercise: fixture.squatExercise, suggestion: range))

        // A logged set, a skipped exercise and a held set never quick-log.
        _ = store.toggleCompleted(curlSet, exercise: fixture.curlExercise, day: fixture.day, in: ctx)
        #expect(!store.model.canQuickLog(curlSet, exercise: fixture.curlExercise, suggestion: nil))
        let plank = addNonLoadExercise(.time, to: fixture)
        store.materializeSets(for: fixture.day, in: ctx)
        let hold = try #require(plank.sortedLoggedSets.first)
        #expect(!store.model.canQuickLog(hold, exercise: plank, suggestion: nil))
        fixture.squatExercise.status = .skipped
        #expect(!store.model.canQuickLog(squatSet, exercise: fixture.squatExercise, suggestion: range))
    }

    @Test("Editing a logged set keeps it logged with its time; only the confirmed values change")
    func sr_d4780c52_ak_p72v_amendKeepsSetLogged() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.curlExercise.sortedLoggedSets.first)
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 20, reps: 10, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)
        let stamp = try #require(set.completedAt)

        store.model.beginEditing(set, exercise: fixture.curlExercise)
        #expect(store.model.pending[set.id] == TrainingSessionModel.PendingSet(weight: 20, reps: 10, rpe: 8))
        #expect(TrainingSessionModel.isCompleted(set))
        store.model.setRPE(9.3, set: set, exercise: fixture.curlExercise, suggestion: nil)
        store.model.setReps(8, set: set, exercise: fixture.curlExercise, suggestion: nil)
        store.amend(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)

        #expect(set.completedAt == stamp)
        #expect(set.reps == 8)
        #expect(set.rpe == 9.5)
        #expect(set.weight == 20)
        #expect(store.model.pending[set.id] == nil)

        // An open set is left alone.
        let open = try #require(fixture.curlExercise.sortedLoggedSets.last)
        #expect(store.amend(open, exercise: fixture.curlExercise, day: fixture.day, in: ctx) == nil)
        #expect(open.completedAt == nil)
    }

    // MARK: - Replace rebuilds rows (#422)

    private func makePushUp(in fixture: Fixture) -> Exercise {
        let pushUp = Exercise(); pushUp.name = "Push-Up"; pushUp.kind = .accessory
        pushUp.target = .reps; pushUp.load = .bodyweight; pushUp.profile = fixture.profile
        fixture.context.insert(pushUp)
        return pushUp
    }

    @Test("Replacing a loaded lift with bodyweight reps rebuilds open rows; the exercise isn't done")
    func sr_e8619db6_ak_c35r_substitutionToBodyweightRebuildsOpenRows() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let pushUp = makePushUp(in: fixture)
        store.materializeSets(for: fixture.day, in: ctx)
        let oldIDs = Set(fixture.squatExercise.loggedSets.map(\.id))
        let firstOld = try #require(fixture.squatExercise.sortedLoggedSets.first)
        store.model.touched.insert(firstOld.id)
        store.model.targetWeights[firstOld.id] = 80

        store.applySubstitution(pushUp, to: fixture.squatExercise, in: ctx)

        let rows = fixture.squatExercise.sortedLoggedSets
        #expect(rows.count == 3)
        #expect(rows.map(\.setIndex) == [0, 1, 2])
        #expect(Set(rows.map(\.id)).isDisjoint(with: oldIDs))
        #expect(rows.allSatisfy { $0.reps == 0 && $0.completedAt == nil })
        #expect(rows.allSatisfy { !TrainingSessionModel.isCompleted($0) })
        #expect(TrainingSessionModel.activeSet(in: fixture.squatExercise)?.id == rows.first?.id)
        #expect(!TrainingSessionModel.isExerciseDone(fixture.squatExercise))
        // Session state keyed by the old rows is gone.
        #expect(!store.model.touched.contains(firstOld.id))
        #expect(store.model.targetWeights[firstOld.id] == nil)
    }

    @Test("Replacing bodyweight reps with a loaded lift rebuilds rows with the planned reps")
    func sr_e8619db6_ak_c35r_substitutionToLoadedPrefillsPlannedReps() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let pushUp = makePushUp(in: fixture)
        let slot = PlannedExercise()
        slot.exercise = pushUp
        slot.plannedSets = 2
        slot.plannedReps = 12
        slot.day = fixture.day
        slot.sortOrder = 2
        fixture.context.insert(slot)
        fixture.context.saveChanges()
        store.materializeSets(for: fixture.day, in: ctx)
        #expect(slot.sortedLoggedSets.map(\.reps) == [0, 0])

        store.applySubstitution(fixture.squat, to: slot, in: ctx)

        #expect(slot.loggedExercise?.id == fixture.squat.id)
        #expect(slot.sortedLoggedSets.map(\.reps) == [12, 12])
        #expect(slot.sortedLoggedSets.allSatisfy { !TrainingSessionModel.isCompleted($0) })
    }

    @Test("Replace is refused once a set is logged, and for a skipped exercise")
    func sr_e8619db6_ak_gyxt_substitutionGatedOnLoggedSet() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let pushUp = makePushUp(in: fixture)
        store.materializeSets(for: fixture.day, in: ctx)
        #expect(SessionLogStore.canReplace(fixture.squatExercise))
        let first = try #require(fixture.squatExercise.sortedLoggedSets.first)
        first.weight = 80
        first.completedAt = Date()
        fixture.context.saveChanges()
        let ids = fixture.squatExercise.sortedLoggedSets.map(\.id)

        #expect(!SessionLogStore.canReplace(fixture.squatExercise))
        store.applySubstitution(pushUp, to: fixture.squatExercise, in: ctx)

        #expect(fixture.squatExercise.loggedExercise == nil)
        #expect(fixture.squatExercise.sortedLoggedSets.map(\.id) == ids)
        #expect(first.weight == 80)

        fixture.curlExercise.status = .skipped
        #expect(!SessionLogStore.canReplace(fixture.curlExercise))
    }

    @Test("Replace and Remove wait while a deleted logged set is still undoable")
    func sr_e8619db6_ak_gyxt_substitutionWaitsForUndoableLoggedSet() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let pushUp = makePushUp(in: fixture)
        store.materializeSets(for: fixture.day, in: ctx)
        let first = try #require(fixture.squatExercise.sortedLoggedSets.first)
        first.weight = 80
        first.completedAt = Date()
        fixture.context.saveChanges()
        store.deleteSet(first, exercise: fixture.squatExercise, in: ctx)
        #expect(SessionLogStore.canReplace(fixture.squatExercise))
        #expect(store.model.hasDeletedLoggedSet(exerciseID: fixture.squatExercise.id))

        #expect(!store.applySubstitution(pushUp, to: fixture.squatExercise, in: ctx))
        #expect(fixture.squatExercise.loggedExercise == nil)
        #expect(store.model.hasDeleted(exerciseID: fixture.squatExercise.id))
    }

    @Test("An empty gym-added exercise can be removed; not once logged, never a planned one")
    func sr_d58a3870_ak_v6hz_removeExtraOnlyWhileEmpty() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        store.addExtra(fixture.curl, to: fixture.day, in: ctx)
        let extra = try #require(fixture.day.sortedExercises.last)
        #expect(extra.plannedSets == 0)

        // Planned exercises never offer Remove.
        #expect(!SessionLogStore.canRemoveExtra(fixture.squatExercise))
        #expect(!store.removeExtra(fixture.squatExercise, in: ctx))
        #expect(fixture.day.exercises.count == 3)

        // Logged → refused.
        let row = try #require(extra.sortedLoggedSets.first)
        row.weight = 20
        row.reps = 10
        row.completedAt = Date()
        fixture.context.saveChanges()
        #expect(!SessionLogStore.canRemoveExtra(extra))
        #expect(!store.removeExtra(extra, in: ctx))
        #expect(fixture.day.exercises.count == 3)

        // Reopened through the session (values back to pending, no logged set left) → removable.
        let reopened = store.toggleCompleted(row, exercise: extra, day: fixture.day, in: ctx)
        #expect(reopened.didReactivate)
        #expect(store.removeExtra(extra, in: ctx))
        #expect(fixture.day.sortedExercises.map(\.id) == [fixture.squatExercise.id, fixture.curlExercise.id])
    }

    // MARK: - Add extra

    @Test("addExtra appends a new PlannedExercise with the next sortOrder and zeroed plan targets")
    func sr_d58a3870_ak_h009_addExtraAppendsWithNextSortOrder() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.addExtra(fixture.curl, to: fixture.day, in: ctx)

        let extra = try #require(fixture.day.sortedExercises.last)
        #expect(extra.sortOrder == 2)
        #expect(extra.exercise?.id == fixture.curl.id)
        #expect(extra.plannedSets == 0)
        #expect(extra.plannedReps == 0)
    }

    @Test("addExtra on an empty day gets sortOrder 0")
    func sr_d58a3870_ak_h009_addExtraOnEmptyDayGetsSortOrderZero() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let emptyDay = TrainingDay(); fixture.context.insert(emptyDay)

        store.addExtra(fixture.curl, to: emptyDay, in: ctx)

        let extra = try #require(emptyDay.sortedExercises.first)
        #expect(extra.sortOrder == 0)
    }

    @Test("addExtra creates a single open (unlogged) LoggedSet row")
    func sr_d58a3870_ak_h009_addExtraCreatesSingleOpenLogOnlySet() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.addExtra(fixture.curl, to: fixture.day, in: ctx)

        let extra = try #require(fixture.day.sortedExercises.last)
        #expect(extra.loggedSets.count == 1)
        let set = try #require(extra.sortedLoggedSets.first)
        #expect(set.setIndex == 0)
        #expect(set.completedAt == nil)
        #expect(set.weight == 0)
        #expect(set.reps == 0)
        #expect(set.durationSeconds == nil)
        #expect(extra.tonnage == 0)
        #expect(!extra.isLogged)
    }

    @Test("Adding two extras yields strictly increasing sortOrder")
    func sr_d58a3870_ak_h009_addExtraTwiceGetsStrictlyIncreasingSortOrder() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.addExtra(fixture.curl, to: fixture.day, in: ctx)
        store.addExtra(fixture.curl, to: fixture.day, in: ctx)

        #expect(fixture.day.sortedExercises.map(\.sortOrder) == [0, 1, 2, 3])
    }

    // MARK: - Reactivate

    @Test("Reactivating a completed set fills the pending buffer and clears the persisted fields")
    func sr_022ab33d_ak_nmwh_reactivateFillsBufferAndClearsFields() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.curlExercise.sortedLoggedSets.first)
        set.weight = 22.5
        set.reps = 10
        set.rpe = 7.5
        set.completedAt = Date()
        ctx.context.saveChanges()

        let outcome = store.toggleCompleted(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)

        #expect(outcome.didReactivate)
        #expect(set.weight == 0)
        #expect(set.reps == 0)
        #expect(set.rpe == nil)
        #expect(set.completedAt == nil)
        #expect(!TrainingSessionModel.isCompleted(set))
        let pending = try #require(store.model.pending[set.id])
        #expect(pending.weight == 22.5)
        #expect(pending.reps == 10)
        #expect(pending.rpe == 7.5)
    }

    @Test("Reactivating a completed .reps set clears reps so it does not snap back to completed")
    func sr_022ab33d_ak_nmwh_reactivateRepsSetReopensRow() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(exercise.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: nil, reps: 15, rpe: 7)
        _ = store.toggleCompleted(set, exercise: exercise, day: fixture.day, in: ctx)
        #expect(set.reps == 15)
        #expect(TrainingSessionModel.isCompleted(set))

        let outcome = store.toggleCompleted(set, exercise: exercise, day: fixture.day, in: ctx)

        #expect(outcome.didReactivate)
        #expect(set.reps == 0)
        #expect(set.completedAt == nil)
        #expect(set.isSkipped)
        #expect(!TrainingSessionModel.isCompleted(set))
        #expect(store.model.pending[set.id]?.reps == 15)
    }

    @Test("Reactivating a completed set reopens the row for every .reps-defaulting exercise kind",
          arguments: [ExerciseKind.warmUp, .mobility, .rehab])
    func sr_022ab33d_ak_nmwh_reactivateReopensRepsForAllRepsKinds(kind: ExerciseKind) throws {
        let fixture = try makeFixture()
        let metric = Exercise(); metric.name = "Kind Check"; metric.kind = kind
        metric.profile = fixture.profile
        fixture.context.insert(metric)
        #expect(!metric.isLoaded && metric.target == .reps)

        let planned = PlannedExercise()
        planned.exercise = metric
        planned.plannedSets = 1
        planned.plannedReps = 15
        planned.day = fixture.day
        planned.sortOrder = 2
        fixture.context.insert(planned)

        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(planned.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: nil, reps: 15, rpe: 7)
        _ = store.toggleCompleted(set, exercise: planned, day: fixture.day, in: ctx)
        #expect(TrainingSessionModel.isCompleted(set))

        _ = store.toggleCompleted(set, exercise: planned, day: fixture.day, in: ctx)

        #expect(!TrainingSessionModel.isCompleted(set))
    }

    /// Distinguishes the two setups exercised by `sr_022ab33d_ak_nmwh_reactivateLoadAndTimeStillReopen` — a loaded
    /// (weight) exercise vs. a bodyweight `.time`-targeted one.
    private enum LoadOrTimeCase: Sendable {
        case loaded
        case time
    }

    @Test("Reactivating a completed loaded or .time set still reopens the row",
          arguments: [LoadOrTimeCase.loaded, .time])
    private func sr_022ab33d_ak_nmwh_reactivateLoadAndTimeStillReopen(testCase: LoadOrTimeCase) throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let set: LoggedSet
        let exercise: PlannedExercise

        if testCase == .loaded {
            store.materializeSets(for: fixture.day, in: ctx)
            exercise = fixture.curlExercise
            set = try #require(exercise.sortedLoggedSets.first)
            store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 22.5, reps: 10, rpe: 7.5)
        } else {
            exercise = addNonLoadExercise(.time, to: fixture)
            store.materializeSets(for: fixture.day, in: ctx)
            set = try #require(exercise.sortedLoggedSets.first)
            store.model.pending[set.id] = TrainingSessionModel.PendingSet(
                weight: nil, reps: 0, rpe: 7, durationSeconds: 45
            )
        }

        _ = store.toggleCompleted(set, exercise: exercise, day: fixture.day, in: ctx)
        #expect(TrainingSessionModel.isCompleted(set))

        let outcome = store.toggleCompleted(set, exercise: exercise, day: fixture.day, in: ctx)

        #expect(outcome.didReactivate)
        #expect(set.reps == 0)
        #expect(!TrainingSessionModel.isCompleted(set))
    }

    // MARK: - Day lifecycle

    @Test("finish marks the day completed and stamps a duration when none was set")
    func sr_a25d52b8_ak_pvh4_finishStampsDuration() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(fixture.day, duration: 3600, in: ctx)

        #expect(fixture.day.status == .completed)
        #expect(fixture.day.durationSeconds == 3600)
    }

    @Test("finish does not overwrite an existing duration")
    func sr_a25d52b8_ak_pvh4_finishKeepsExistingDuration() throws {
        let fixture = try makeFixture()
        fixture.day.durationSeconds = 1234
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(fixture.day, duration: 3600, in: ctx)

        #expect(fixture.day.durationSeconds == 1234)
    }

    @Test("reopen returns the previous duration and resets the day to planned with duration cleared")
    func sr_a7fc38ca_ak_vst3_reopenReturnsOldDurationAndResetsStatus() throws {
        let fixture = try makeFixture()
        fixture.day.status = .completed
        fixture.day.durationSeconds = 4200
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        let returned = store.reopen(fixture.day, in: ctx)

        #expect(returned == 4200)
        #expect(fixture.day.status == .planned)
        #expect(fixture.day.durationSeconds == nil)
    }

    @Test("reopen preserves the finish-time analytics fields — unrecoverable once cleared (issue #305)")
    func sr_a7fc38ca_ak_vst3_reopenPreservesFinishTimeMetrics() throws {
        let fixture = try makeFixture()
        fixture.day.status = .completed
        fixture.day.durationSeconds = 4200
        fixture.day.timeToFirstSetSeconds = 30
        fixture.day.averageSetGapSeconds = 90
        fixture.day.setGapSampleCount = 4
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.reopen(fixture.day, in: ctx)

        #expect(fixture.day.timeToFirstSetSeconds == 30)
        #expect(fixture.day.averageSetGapSeconds == 90)
        #expect(fixture.day.setGapSampleCount == 4)
    }

    @Test("finish -> reopen -> re-finish never ends .completed with the finish-time analytics nil (issue #305)")
    func sr_a7fc38ca_ak_vst3_reopenThenRefinishNeverEndsWithNilAnalytics() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(
            fixture.day, duration: 1800,
            metrics: SessionLogStore.SessionFinishMetrics(
                timeToFirstSet: 30, averageSetGap: 90, setGapSampleCount: 4
            ),
            in: ctx
        )

        // Reopen: the stopwatch slot (and with it, the only inputs a fresh finish could re-derive
        // these fields from) is already gone by this point, mirroring the real screen flow.
        store.reopen(fixture.day, in: ctx)
        // Re-finish with no fresh metrics available — `finish`'s only-if-nil stamping must keep
        // the originally-recorded values instead of leaving them nil forever.
        store.finish(fixture.day, duration: nil, in: ctx)

        #expect(fixture.day.status == .completed)
        #expect(fixture.day.timeToFirstSetSeconds == 30)
        #expect(fixture.day.averageSetGapSeconds == 90)
        #expect(fixture.day.setGapSampleCount == 4)
    }

    @Test("reopen with a foreign-owned slot (canClaimSlot false) leaves the recorded duration recoverable (issue #305)")
    func sr_a7fc38ca_ak_t0ts_reopenWithForeignSlotPreservesDuration() throws {
        let fixture = try makeFixture()
        fixture.day.status = .completed
        fixture.day.durationSeconds = 3600
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        let returned = store.reopen(fixture.day, in: ctx, canClaimSlot: false)

        #expect(returned == 3600)
        #expect(fixture.day.status == .planned)
        // Unlike a successful claim, the duration is NOT cleared — there is no stopwatch that
        // will re-derive it, so it stays on the day as the only recoverable record of it.
        #expect(fixture.day.durationSeconds == 3600)
    }

    @Test("reopen with a successful claim clears startedAt so a re-run re-stamps its own start (issue #392)")
    func sr_a7fc38ca_ak_t0ts_reopenWithClaimClearsStartedAt() throws {
        let fixture = try makeFixture()
        fixture.day.status = .completed
        fixture.day.durationSeconds = 3600
        fixture.day.startedAt = Date(timeIntervalSinceReferenceDate: 0)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.reopen(fixture.day, in: ctx)

        #expect(fixture.day.startedAt == nil)
    }

    @Test("reopen with a foreign-owned slot (canClaimSlot false) STILL clears startedAt — unlike durationSeconds")
    func sr_a7fc38ca_ak_t0ts_reopenWithForeignSlotStillClearsStartedAt() throws {
        let fixture = try makeFixture()
        fixture.day.status = .completed
        fixture.day.durationSeconds = 3600
        let stamp = Date(timeIntervalSinceReferenceDate: 0)
        fixture.day.startedAt = stamp
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.reopen(fixture.day, in: ctx, canClaimSlot: false)

        // Unlike durationSeconds (kept because discarding a recorded one is irrecoverable),
        // startedAt clears unconditionally: leaving it would let a LATER successful Start pair
        // this run's completions with a stale start from a run that never actually reached them.
        #expect(fixture.day.startedAt == nil)
        // durationSeconds itself is untouched by this change — still recoverable as before.
        #expect(fixture.day.durationSeconds == 3600)
    }

    @Test("stampStartedAt sets startedAt on a day that has none (issue #392)")
    func sr_47f14f24_ak_nmkf_stampStartedAtSetsWhenNil() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let stamp = Date(timeIntervalSinceReferenceDate: 0)

        store.stampStartedAt(fixture.day, at: stamp, in: ctx)

        #expect(fixture.day.startedAt == stamp)
    }

    @Test("stampStartedAt leaves an existing startedAt untouched (only-if-nil, issue #392)")
    func sr_47f14f24_ak_nmkf_stampStartedAtKeepsExistingValue() throws {
        let fixture = try makeFixture()
        let original = Date(timeIntervalSinceReferenceDate: 0)
        fixture.day.startedAt = original
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.stampStartedAt(fixture.day, at: Date(timeIntervalSinceReferenceDate: 1000), in: ctx)

        // The only-if-nil guard: this is what protects a reopened-and-restarted day from
        // pairing this run's finish with a previous run's start.
        #expect(fixture.day.startedAt == original)
    }

    @Test("stampStartedAt after a reopen cleared startedAt records the new date (issue #392)")
    func sr_a7fc38ca_ak_t0ts_stampStartedAtAfterReopenRecordsNewDate() throws {
        let fixture = try makeFixture()
        fixture.day.status = .completed
        fixture.day.startedAt = Date(timeIntervalSinceReferenceDate: 0)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.reopen(fixture.day, in: ctx)
        #expect(fixture.day.startedAt == nil)

        let stamp = Date(timeIntervalSinceReferenceDate: 2000)
        store.stampStartedAt(fixture.day, at: stamp, in: ctx)

        #expect(fixture.day.startedAt == stamp)
    }

    @Test("skip marks the day skipped and clears any recorded duration")
    func sr_1f5931d6_ak_p23g_skipMarksSkippedAndClearsDuration() throws {
        let fixture = try makeFixture()
        fixture.day.durationSeconds = 1800
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.skip(fixture.day, in: ctx)

        #expect(fixture.day.status == .skipped)
        #expect(fixture.day.durationSeconds == nil)
    }

    @Test("skip clears startedAt (issue #392)")
    func sr_1f5931d6_ak_p23g_skipClearsStartedAt() throws {
        let fixture = try makeFixture()
        fixture.day.startedAt = Date(timeIntervalSinceReferenceDate: 0)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.skip(fixture.day, in: ctx)

        #expect(fixture.day.startedAt == nil)
    }

    @Test("skip clears the finish-time analytics fields (issue #269)")
    func sr_1f5931d6_ak_p23g_skipClearsFinishTimeMetrics() throws {
        let fixture = try makeFixture()
        fixture.day.timeToFirstSetSeconds = 30
        fixture.day.averageSetGapSeconds = 90
        fixture.day.setGapSampleCount = 4
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.skip(fixture.day, in: ctx)

        #expect(fixture.day.timeToFirstSetSeconds == nil)
        #expect(fixture.day.averageSetGapSeconds == nil)
        #expect(fixture.day.setGapSampleCount == nil)
    }

    // MARK: - Reset (issue #569)

    @Test("resetStart drops logged sets, start, time and skips, and lays the rows out fresh from the plan")
    func sr_08033b1f_ak_v8n1_resetStartRestoresThePlannedDay() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 80, reps: 5, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        _ = store.skipExercise(fixture.curlExercise, day: fixture.day, in: ctx)
        fixture.squatExercise.dailyFormDecision = .accepted
        fixture.day.startedAt = Date(timeIntervalSinceReferenceDate: 0)
        fixture.day.durationSeconds = 600
        fixture.day.timeToFirstSetSeconds = 30
        fixture.day.averageSetGapSeconds = 90
        fixture.day.setGapSampleCount = 1

        store.resetStart(fixture.day, in: ctx)

        #expect(fixture.day.status == .planned)
        #expect(fixture.day.startedAt == nil)
        #expect(fixture.day.durationSeconds == nil)
        #expect(fixture.day.timeToFirstSetSeconds == nil)
        #expect(fixture.day.averageSetGapSeconds == nil)
        #expect(fixture.day.setGapSampleCount == nil)
        #expect(fixture.curlExercise.status == .planned)
        #expect(fixture.squatExercise.dailyFormDecision == nil)
        #expect(fixture.squatExercise.sortedLoggedSets.count == 3)
        #expect(fixture.curlExercise.sortedLoggedSets.count == 2)
        #expect(fixture.squatExercise.sortedLoggedSets.map(\.setIndex) == [0, 1, 2])
        let rows = fixture.day.exercises.flatMap(\.loggedSets)
        #expect(rows.allSatisfy { !$0.holdsRecordedValue })
        #expect(try fixture.context.fetchCount(FetchDescriptor<LoggedSet>()) == 5)
    }

    @Test("resetStart keeps an exercise added at the gym, with one open row")
    func sr_08033b1f_ak_njcn_resetStartKeepsGymAddedExercise() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let extra = store.addExtra(fixture.curl, to: fixture.day, in: ctx)
        store.addSet(to: extra, day: fixture.day, in: ctx)

        store.resetStart(fixture.day, in: ctx)

        #expect(fixture.day.exercises.count == 3)
        #expect(extra.sortedLoggedSets.count == 1)
    }

    @Test("resetStart leaves a finished, skipped or ride day alone")
    func sr_08033b1f_ak_q97c_resetStartOnlyTouchesPlannedStrength() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        fixture.day.startedAt = Date(timeIntervalSinceReferenceDate: 0)
        fixture.day.status = .completed

        store.resetStart(fixture.day, in: ctx)
        #expect(fixture.day.status == .completed)
        #expect(fixture.day.startedAt != nil)
        #expect(!SessionLogStore.canResetStart(fixture.day, ownsStopwatch: true))

        fixture.day.status = .planned
        fixture.day.sessionType = .cycling
        store.resetStart(fixture.day, in: ctx)
        #expect(fixture.day.startedAt != nil)
        #expect(!SessionLogStore.canResetStart(fixture.day, ownsStopwatch: true))
    }

    @Test("canResetStart: only a planned day that carries something of a start")
    func sr_08033b1f_ak_q97c_canResetStartNeedsAStart() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        // Pre-filled rows alone are not a start.
        #expect(!SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))
        #expect(SessionLogStore.canResetStart(fixture.day, ownsStopwatch: true))

        fixture.day.durationSeconds = 120
        #expect(SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))
        fixture.day.durationSeconds = nil

        fixture.day.startedAt = Date()
        #expect(SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))
        fixture.day.startedAt = nil
        #expect(!SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))

        // A skipped exercise alone is something to reset, and so is a logged set alone.
        fixture.curlExercise.status = .skipped
        #expect(SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))
        fixture.curlExercise.status = .planned
        #expect(!SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))

        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        set.reps = 5
        set.weight = 80
        set.completedAt = Date()
        #expect(SessionLogStore.canResetStart(fixture.day, ownsStopwatch: false))
    }

    // MARK: - Start (issue #600)

    @Test("offersStart: a planned, unstarted strength day without logged sets")
    func sr_47f14f24_ak_nmkf_offersStartBeforeTheFirstSet() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        // Pre-filled rows are not a logged set.
        #expect(SessionLogStore.offersStart(fixture.day, isArmed: false))
        // A running (or paused) stopwatch on this day is already started.
        #expect(!SessionLogStore.offersStart(fixture.day, isArmed: true))
    }

    @Test("offersStart: gone once a set is logged, the day was started, finished or is a ride")
    func sr_47f14f24_ak_nmkf_offersStartOnlyOnce() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        // Banked or slot-less start (a ride held the slot, or another day took it over).
        fixture.day.startedAt = Date()
        #expect(!SessionLogStore.offersStart(fixture.day, isArmed: false))
        fixture.day.startedAt = nil

        fixture.day.sessionType = .cycling
        #expect(!SessionLogStore.offersStart(fixture.day, isArmed: false))
        fixture.day.sessionType = .strength

        fixture.day.status = .completed
        #expect(!SessionLogStore.offersStart(fixture.day, isArmed: false))
        fixture.day.status = .planned

        let set = try #require(fixture.curlExercise.sortedLoggedSets.first)
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 20, reps: 10, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)
        #expect(!SessionLogStore.offersStart(fixture.day, isArmed: false))
    }

    // MARK: - Finish-time metrics (issue #269)

    @Test("finish stamps all three finish-time metrics when none are set")
    func sr_a25d52b8_ak_pvh4_finishStampsAllMetrics() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let metrics = SessionLogStore.SessionFinishMetrics(
            timeToFirstSet: 12, averageSetGap: 75, setGapSampleCount: 3
        )

        store.finish(fixture.day, duration: 3600, metrics: metrics, in: ctx)

        #expect(fixture.day.timeToFirstSetSeconds == 12)
        #expect(fixture.day.averageSetGapSeconds == 75)
        #expect(fixture.day.setGapSampleCount == 3)
    }

    @Test("A second finish does not overwrite already-stamped finish-time metrics")
    func sr_a25d52b8_ak_pvh4_finishDoesNotOverwriteExistingMetrics() throws {
        let fixture = try makeFixture()
        fixture.day.timeToFirstSetSeconds = 12
        fixture.day.averageSetGapSeconds = 75
        fixture.day.setGapSampleCount = 3
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        let metrics = SessionLogStore.SessionFinishMetrics(
            timeToFirstSet: 99, averageSetGap: 999, setGapSampleCount: 9
        )

        store.finish(fixture.day, duration: 3600, metrics: metrics, in: ctx)

        #expect(fixture.day.timeToFirstSetSeconds == 12)
        #expect(fixture.day.averageSetGapSeconds == 75)
        #expect(fixture.day.setGapSampleCount == 3)
    }

    @Test("finish with the default (empty) metrics leaves the finish-time fields nil")
    func sr_a25d52b8_ak_pvh4_finishWithDefaultMetricsLeavesFieldsNil() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        store.finish(fixture.day, duration: 3600, in: ctx)

        #expect(fixture.day.timeToFirstSetSeconds == nil)
        #expect(fixture.day.averageSetGapSeconds == nil)
        #expect(fixture.day.setGapSampleCount == nil)
        #expect(fixture.day.durationSeconds == 3600)
    }

    @Test("skip leaves already-logged sets intact — non-destructive and reversible")
    func sr_1f5931d6_ak_p23g_skipLeavesLoggedSetsIntact() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        store.skip(fixture.day, in: ctx)

        #expect(fixture.squatExercise.loggedSets.contains { $0.id == set.id })
        #expect(fixture.day.status == .skipped)
    }

    // MARK: - resolvedDuration (pure)

    @Test("resolvedDuration keeps an already-recorded duration, ignoring the stopwatch's elapsed time")
    func sr_a25d52b8_ak_pvh4_resolvedDurationKeepsExisting() {
        let resolved = SessionLogStore.resolvedDuration(elapsed: 120, existing: 3600)

        #expect(resolved == 3600)
    }

    @Test("resolvedDuration falls back to the stopwatch's elapsed time when nothing is recorded yet")
    func sr_a25d52b8_ak_pvh4_resolvedDurationComputesElapsed() {
        let resolved = SessionLogStore.resolvedDuration(elapsed: 90, existing: nil)

        #expect(resolved == 90)
    }

    @Test("resolvedDuration is nil when the stopwatch never started and nothing is recorded")
    func sr_a25d52b8_ak_pvh4_resolvedDurationNilWhenNeitherSet() {
        let resolved = SessionLogStore.resolvedDuration(elapsed: nil, existing: nil)

        #expect(resolved == nil)
    }

    // MARK: - Auto-advance

    @Test("Completing the last open set of an exercise advances to the next open exercise")
    func sr_7fe2f10a_ak_qpqx_advanceToExerciseIdOnCompletion() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        // Complete all squat sets except the last one directly, then complete the last through
        // the store so advance-detection runs on a genuinely-last completion.
        let squatSets = fixture.squatExercise.sortedLoggedSets
        for set in squatSets.dropLast() {
            set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        ctx.context.saveChanges()

        let lastSet = try #require(squatSets.last)
        store.model.pending[lastSet.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(lastSet, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.advanceToExerciseId == fixture.curlExercise.id)
    }

    @Test("Finishing the last open exercise moves on to none; finished ones keep showing in the day's order")
    func sr_7fe2f10a_ak_pxff_lastExerciseMovesOnToNone() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        for set in fixture.squatExercise.sortedLoggedSets + fixture.curlExercise.sortedLoggedSets.dropLast() {
            set.weight = 20; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        ctx.context.saveChanges()
        let lastSet = try #require(fixture.curlExercise.sortedLoggedSets.last)
        store.model.pending[lastSet.id] = TrainingSessionModel.PendingSet(weight: 20, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(lastSet, exercise: fixture.curlExercise, day: fixture.day, in: ctx)
        #expect(outcome.advanceToExerciseId == nil)
    }

    @Test("Every exercise of a day shows in its order, finished and skipped ones included")
    func sr_7fe2f10a_ak_vygw_finishedKeepShowing() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let order = fixture.day.sortedExercises.map(\.id)
        for set in fixture.squatExercise.sortedLoggedSets {
            set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        fixture.curlExercise.status = .skipped
        ctx.context.saveChanges()
        // The card stack shows `sortedExercises` as it is (issue #898: nothing is hidden).
        #expect(fixture.day.sortedExercises.map(\.id) == order)
        #expect(Set(order) == [fixture.squatExercise.id, fixture.curlExercise.id])
    }

    @Test("Completing a set with open siblings in the same exercise does not advance")
    func sr_7fe2f10a_ak_qpqx_noAdvanceWhileSetsRemainOpen() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.advanceToExerciseId == nil)
    }

    // MARK: - Non-load measurement

    @Test(".reps set with reps > 0 and weight 0 is performed, not skipped")
    func sr_d4780c52_ak_pmwn_repsSetPerformedWithZeroWeight() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(exercise.sortedLoggedSets.first)
        set.reps = 15
        #expect(set.weight == 0)
        // Review 20: an open row's reps are the plan's; only the check-off makes it performed.
        #expect(set.isSkipped)
        set.completedAt = Date()

        #expect(!set.isSkipped)
        #expect(exercise.performedSets.map(\.id) == [set.id])
    }

    @Test(".reps set with reps == 0 is skipped")
    func sr_d4780c52_ak_pmwn_repsSetSkippedWithZeroReps() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(exercise.sortedLoggedSets.first)

        #expect(set.isSkipped)
        #expect(exercise.performedSets.isEmpty)
    }

    @Test(".time set with duration > 0 is performed; duration 0 (or nil) is skipped")
    func sr_d4780c52_ak_pmwn_timeSetPerformedOnlyWithPositiveDuration() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.time, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(exercise.sortedLoggedSets.first)

        #expect(set.isSkipped)
        set.durationSeconds = 30
        #expect(!set.isSkipped)
        set.durationSeconds = 0
        #expect(set.isSkipped)
    }

    @Test("complete writes durationSeconds; reactivate clears it and restores it to pending")
    func sr_d4780c52_ak_dwrd_completeAndReactivateCarryDuration() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.time, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(exercise.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(
            weight: nil, reps: 0, rpe: 7, durationSeconds: 45
        )
        _ = store.toggleCompleted(set, exercise: exercise, day: fixture.day, in: ctx)
        #expect(set.durationSeconds == 45)
        #expect(set.completedAt != nil)
        #expect(TrainingSessionModel.isCompleted(set))

        let outcome = store.toggleCompleted(set, exercise: exercise, day: fixture.day, in: ctx)
        #expect(outcome.didReactivate)
        #expect(set.durationSeconds == nil)
        #expect(set.reps == 0)
        #expect(!TrainingSessionModel.isCompleted(set))
        let pending = try #require(store.model.pending[set.id])
        #expect(pending.durationSeconds == 45)
    }

    @Test("addSet carries the previous (completed) row's duration forward for .time exercises")
    func sr_022ab33d_ak_h9pp_addSetCarriesDurationForward() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.time, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let last = try #require(exercise.sortedLoggedSets.last)
        last.durationSeconds = 40
        last.rpe = 7
        last.completedAt = Date()
        ctx.context.saveChanges()

        store.addSet(to: exercise, day: fixture.day, in: ctx)

        let newSet = try #require(exercise.sortedLoggedSets.last)
        let pending = try #require(store.model.pending[newSet.id])
        #expect(pending.durationSeconds == 40)
    }

    @Test("undoDeleteSet restores the deleted set's durationSeconds")
    func sr_022ab33d_ak_nzf7_undoDeleteRestoresDuration() throws {
        let fixture = try makeFixture()
        let exercise = addNonLoadExercise(.time, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(exercise.sortedLoggedSets.first)
        set.durationSeconds = 25
        ctx.context.saveChanges()

        store.deleteSet(set, exercise: exercise, in: ctx)
        store.undoDeleteSet(for: exercise, in: ctx)

        let restored = try #require(exercise.sortedLoggedSets.first)
        #expect(restored.durationSeconds == 25)
    }

    @Test("undoDeleteSet restores a logged set's reps, weight, RPE and completion time")
    func sr_022ab33d_ak_nzf7_undoDeleteRestoresLoggedValues() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        let done = Date(timeIntervalSince1970: 1_795_341_600)
        set.reps = 4
        set.weight = 92.5
        set.rpe = 8.5
        set.completedAt = done
        ctx.context.saveChanges()

        store.deleteSet(set, exercise: fixture.squatExercise, in: ctx)
        #expect(fixture.squatExercise.loggedSets.count == 2)
        store.undoDeleteSet(for: fixture.squatExercise, in: ctx)

        let restored = try #require(fixture.squatExercise.sortedLoggedSets.first)
        #expect(restored.reps == 4)
        #expect(restored.weight == 92.5)
        #expect(restored.rpe == 8.5)
        #expect(restored.completedAt == done)
    }

    @Test("Completing a .reps or .time set never yields a newRecord")
    func sr_4a811513_ak_hf9s_nonLoadSetsNeverYieldRecord() throws {
        let fixture = try makeFixture()
        let repsExercise = addNonLoadExercise(.reps, to: fixture)
        let timeExercise = addNonLoadExercise(.time, to: fixture)
        // Both non-load exercises must carry an OWN kind of .mainLift to exercise the guard
        // meaningfully (measurement, not kind, is what must block the PR prompt here).
        repsExercise.exercise?.kind = .mainLift
        timeExercise.exercise?.kind = .mainLift
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        let repsSet = try #require(repsExercise.sortedLoggedSets.first)
        store.model.pending[repsSet.id] = TrainingSessionModel.PendingSet(weight: nil, reps: 20, rpe: 8)
        let repsOutcome = store.toggleCompleted(repsSet, exercise: repsExercise, day: fixture.day, in: ctx)
        #expect(repsOutcome.newRecord == nil)

        let timeSet = try #require(timeExercise.sortedLoggedSets.first)
        store.model.pending[timeSet.id] = TrainingSessionModel.PendingSet(
            weight: nil, reps: 0, rpe: 8, durationSeconds: 60
        )
        let timeOutcome = store.toggleCompleted(timeSet, exercise: timeExercise, day: fixture.day, in: ctx)
        #expect(timeOutcome.newRecord == nil)
    }

    // MARK: - Auto-finish (issue #43)

    @Test("Completing the day's last open set — out of order, across two exercises — signals shouldAutoFinishDay")
    func sr_edce6efa_ak_p11z_lastSetOutOfOrderSignalsAutoFinish() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        // Complete exercise 2 (curl) entirely first — out of order relative to sortOrder.
        for set in fixture.curlExercise.sortedLoggedSets {
            set.weight = 20; set.reps = 10; set.rpe = 7; set.completedAt = Date()
        }
        // Complete exercise 1 (squat)'s sets except the last one directly.
        let squatSets = fixture.squatExercise.sortedLoggedSets
        for set in squatSets.dropLast() {
            set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        ctx.context.saveChanges()

        let lastSet = try #require(squatSets.last)
        store.model.pending[lastSet.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(lastSet, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.shouldAutoFinishDay)
        #expect(fixture.day.status == .planned)
    }

    @Test("Completing a set while other sets remain open does not signal shouldAutoFinishDay")
    func sr_edce6efa_ak_p11z_openSiblingsSuppressAutoFinish() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)

        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(!outcome.shouldAutoFinishDay)
    }

    @Test("Reactivating a completed set does not signal shouldAutoFinishDay")
    func sr_edce6efa_ak_p11z_reactivateDoesNotSignalAutoFinish() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.curlExercise.sortedLoggedSets.first)
        set.weight = 22.5
        set.reps = 10
        set.rpe = 7.5
        set.completedAt = Date()
        ctx.context.saveChanges()

        let outcome = store.toggleCompleted(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)

        #expect(outcome.didReactivate)
        #expect(!outcome.shouldAutoFinishDay)
    }

    @Test("A day whose only set completes at zero values does not signal shouldAutoFinishDay — all-zero guard")
    func sr_edce6efa_ak_d7tg_allZeroDayDoesNotSignalAutoFinish() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        let metric = Exercise(); metric.name = "Push-Up"; metric.kind = .accessory
        metric.target = .reps; metric.load = .bodyweight; metric.profile = fixture.profile
        fixture.context.insert(metric)

        let zeroDay = TrainingDay(); zeroDay.cycle = fixture.day.cycle; zeroDay.date = fixture.day.date
        fixture.context.insert(zeroDay)

        let planned = PlannedExercise()
        planned.exercise = metric
        planned.plannedSets = 1
        planned.plannedReps = 0
        planned.day = zeroDay
        planned.sortOrder = 0
        fixture.context.insert(planned)

        store.materializeSets(for: zeroDay, in: ctx)
        let set = try #require(planned.sortedLoggedSets.first)

        // No pending values set — defaults resolve reps to the plan's 0, so completion commits
        // an all-zero (unperformed) set.
        let outcome = store.toggleCompleted(set, exercise: planned, day: zeroDay, in: ctx)

        #expect(set.isSkipped)
        #expect(TrainingSessionModel.isCompleted(set))
        #expect(!outcome.shouldAutoFinishDay)
        #expect(zeroDay.status == .planned)
    }

    @Test("A set logged on a skipped day makes it planned again, so its last set finishes it as usual")
    func sr_1f5931d6_ak_g6kr_loggingOnSkippedDayResumesIt() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        for set in fixture.curlExercise.sortedLoggedSets {
            set.weight = 20; set.reps = 10; set.rpe = 7; set.completedAt = Date()
        }
        let squatSets = fixture.squatExercise.sortedLoggedSets
        for set in squatSets.dropLast() {
            set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        fixture.day.status = .skipped
        ctx.context.saveChanges()

        let lastSet = try #require(squatSets.last)
        store.model.pending[lastSet.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(lastSet, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(fixture.day.status == .planned)
        #expect(outcome.shouldAutoFinishDay)
    }

    @Test("A row confirmed empty on a skipped day is no training: the day stays skipped")
    func sr_1f5931d6_ak_g6kr_emptyRowOnSkippedDayKeepsStatus() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        fixture.day.status = .skipped
        ctx.context.saveChanges()

        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 0, reps: 0, rpe: 8)
        _ = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(set.isSkipped)
        #expect(fixture.day.status == .skipped)
    }

    @Test("Reopening a logged set on a skipped day leaves the day skipped")
    func sr_1f5931d6_ak_g6kr_reopeningSetOnSkippedDayKeepsStatus() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let set = try #require(fixture.squatExercise.sortedLoggedSets.first)
        set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        fixture.day.status = .skipped
        ctx.context.saveChanges()

        let outcome = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.didReactivate)
        #expect(fixture.day.status == .skipped)
    }

    @Test("Issue #1117: a main lift's lighter row without RPE shows its kg, no RPE, and logs without one")
    func sr_255d032c_ak_zc34_lighterRowLogsWithoutRPE() throws {
        let fixture = try makeFixture()
        fixture.squatExercise.updateSetPlans([
            SetPlan(reps: 5, rpe: 0, weight: 60), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)
        ])
        fixture.curlExercise.updateSetPlans(Array(repeating: SetPlan(reps: 10, rpe: 0, weight: 20), count: 2))
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let ramp = try #require(fixture.squatExercise.sortedLoggedSets.first)

        let values = store.model.pendingValues(for: ramp, exercise: fixture.squatExercise, suggestion: nil)
        #expect(values.weight == 60)
        #expect(values.rpe == 0)
        _ = store.toggleCompleted(ramp, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        #expect(ramp.completedAt != nil)
        #expect(ramp.weight == 60)
        #expect(ramp.rpe == nil)
        // The work set after it still starts at its planned RPE.
        let work = try #require(fixture.squatExercise.sortedLoggedSets.dropFirst().first)
        #expect(store.model.pendingValues(for: work, exercise: fixture.squatExercise, suggestion: nil).rpe == 8)

        // An accessory row planned without RPE keeps the default of 8.
        let curl = try #require(fixture.curlExercise.sortedLoggedSets.first)
        #expect(store.model.pendingValues(for: curl, exercise: fixture.curlExercise, suggestion: nil).rpe == 8)
    }

    // MARK: - Skip exercise (issue #415)

    @Test("skipExercise keeps the exercise's logged sets and plannedSets intact, and sets status to .skipped")
    func sr_9287b167_ak_dk6z_skipExerciseKeepsSetsIntact() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        let squatSets = fixture.squatExercise.sortedLoggedSets
        squatSets[0].weight = 100; squatSets[0].reps = 5; squatSets[0].rpe = 8
        squatSets[0].completedAt = Date()
        ctx.context.saveChanges()

        _ = store.skipExercise(fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(fixture.squatExercise.status == .skipped)
        #expect(fixture.squatExercise.plannedSets == 3)
        #expect(fixture.squatExercise.sortedLoggedSets.count == 3)
        #expect(fixture.squatExercise.sortedLoggedSets[0].weight == 100)
        #expect(fixture.squatExercise.sortedLoggedSets[0].reps == 5)
        #expect(fixture.squatExercise.sortedLoggedSets[0].rpe == 8)
    }

    @Test("skipExercise's advanceToExerciseId jumps over an already-skipped exercise to the next open one")
    func sr_7fe2f10a_ak_qpqx_skipExerciseAdvancesPastAlreadySkippedExercise() throws {
        let fixture = try makeFixture()
        let extra = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        _ = store.skipExercise(fixture.curlExercise, day: fixture.day, in: ctx)
        let outcome = store.skipExercise(fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.advanceToExerciseId == extra.id)
    }

    @Test("Completing the last set of exercise A advances past a skipped exercise B to open exercise C")
    func sr_7fe2f10a_ak_qpqx_completingLastSetAdvancesPastSkippedExercise() throws {
        let fixture = try makeFixture()
        let extra = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        _ = store.skipExercise(fixture.curlExercise, day: fixture.day, in: ctx)

        let squatSets = fixture.squatExercise.sortedLoggedSets
        for set in squatSets.dropLast() {
            set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        ctx.context.saveChanges()

        let lastSet = try #require(squatSets.last)
        store.model.pending[lastSet.id] = TrainingSessionModel.PendingSet(weight: 100, reps: 5, rpe: 8)
        let outcome = store.toggleCompleted(lastSet, exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(outcome.advanceToExerciseId == extra.id)
    }

    @Test("skipExercise's shouldAutoFinishDay is false while another exercise remains open")
    func sr_edce6efa_ak_qg9z_skipExerciseFalseAutoFinishWhileOtherOpen() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        // Skipping the squat leaves the curl exercise fully open — the day isn't fully logged yet.
        let outcome = store.skipExercise(fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(!outcome.shouldAutoFinishDay)
    }

    @Test(
        """
        skipExercise's shouldAutoFinishDay is true when skipping the day's last open exercise \
        after another was fully logged
        """
    )
    func sr_edce6efa_ak_qg9z_skipExerciseTrueAutoFinishOnLastOpenExercise() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        for set in fixture.squatExercise.sortedLoggedSets {
            set.weight = 100; set.reps = 5; set.rpe = 8; set.completedAt = Date()
        }
        ctx.context.saveChanges()

        // The curl is the only exercise still open; skipping it resolves the whole day.
        let outcome = store.skipExercise(fixture.curlExercise, day: fixture.day, in: ctx)

        #expect(outcome.shouldAutoFinishDay)
        #expect(fixture.day.status == .planned)
    }

    @Test("Calling skipExercise twice on an already-skipped exercise is harmless and stays consistent")
    func sr_9287b167_ak_dk6z_skipExerciseTwiceIsHarmless() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        let first = store.skipExercise(fixture.squatExercise, day: fixture.day, in: ctx)
        let second = store.skipExercise(fixture.squatExercise, day: fixture.day, in: ctx)

        #expect(fixture.squatExercise.status == .skipped)
        #expect(first.advanceToExerciseId == fixture.curlExercise.id)
        #expect(second.advanceToExerciseId == fixture.curlExercise.id)
    }

    @Test("unskipExercise restores .planned status; already-logged sets remain intact")
    func sr_9287b167_ak_z67g_unskipExerciseRestoresPlanned() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)

        let squatSets = fixture.squatExercise.sortedLoggedSets
        squatSets[0].weight = 100; squatSets[0].reps = 5; squatSets[0].rpe = 8
        squatSets[0].completedAt = Date()
        ctx.context.saveChanges()

        _ = store.skipExercise(fixture.squatExercise, day: fixture.day, in: ctx)
        store.unskipExercise(fixture.squatExercise, in: ctx)

        #expect(fixture.squatExercise.status == .planned)
        #expect(fixture.squatExercise.sortedLoggedSets.count == 3)
        #expect(fixture.squatExercise.sortedLoggedSets[0].weight == 100)
    }

    @Test("materializeSets returns the first unskipped exercise's id when the first exercise is already skipped")
    func sr_d4780c52_ak_pbg9_materializeSetsSkipsSkippedExerciseForScrollTarget() throws {
        let fixture = try makeFixture()
        fixture.squatExercise.status = .skipped
        let store = SessionLogStore()
        let ctx = fixture.makeContext()

        let target = store.materializeSets(for: fixture.day, in: ctx)

        #expect(target == fixture.curlExercise.id)
        #expect(fixture.squatExercise.sortedLoggedSets.count == 3)
    }

    @Test("The rest points at the next open set: same exercise, then the next exercise, then any open one")
    func sr_512f8a75_ak_td6k_restNextSetTarget() throws {
        let fixture = try makeFixture()
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        let squats = fixture.squatExercise.sortedLoggedSets
        store.model.pending[squats[0].id] = TrainingSessionModel.PendingSet(weight: 80, reps: 5, rpe: 8)
        _ = store.toggleCompleted(squats[0], exercise: fixture.squatExercise, day: fixture.day, in: ctx)

        let inSame = try #require(RestNextSet.target(
            after: fixture.squatExercise, advanceTo: nil, in: fixture.day
        ))
        #expect(inSame.set.id == squats[1].id)
        #expect(inSame.position == 2 && inSame.count == 3)

        for set in squats.dropFirst() {
            store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 80, reps: 5, rpe: 8)
            _ = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        }
        let next = try #require(RestNextSet.target(
            after: fixture.squatExercise, advanceTo: fixture.curlExercise.id, in: fixture.day
        ))
        #expect(next.exercise.id == fixture.curlExercise.id)
        #expect(next.position == 1 && next.count == 2)
        // No forward target (an exercise left out earlier): the first open set anywhere.
        let fallback = RestNextSet.target(after: fixture.squatExercise, advanceTo: nil, in: fixture.day)
        #expect(fallback?.exercise.id == fixture.curlExercise.id)

        for set in fixture.curlExercise.sortedLoggedSets {
            _ = store.toggleCompleted(set, exercise: fixture.curlExercise, day: fixture.day, in: ctx)
        }
        #expect(RestNextSet.target(after: fixture.curlExercise, advanceTo: nil, in: fixture.day) == nil)
    }

    @Test("The rest follows a jump to a later exercise, past an open one in between")
    func sr_512f8a75_ak_td6k_restNextSetFollowsAJump() throws {
        let fixture = try makeFixture()
        let pushUp = addNonLoadExercise(.reps, to: fixture)
        let store = SessionLogStore()
        let ctx = fixture.makeContext()
        store.materializeSets(for: fixture.day, in: ctx)
        for set in fixture.squatExercise.sortedLoggedSets {
            store.model.pending[set.id] = TrainingSessionModel.PendingSet(weight: 80, reps: 5, rpe: 8)
            _ = store.toggleCompleted(set, exercise: fixture.squatExercise, day: fixture.day, in: ctx)
        }
        // The curl in between is still open, but the athlete jumped to the push-ups.
        let jumped = try #require(RestNextSet.target(
            after: fixture.squatExercise, advanceTo: pushUp.id, in: fixture.day
        ))
        #expect(jumped.exercise.id == pushUp.id)
        #expect(jumped.position == 1 && jumped.count == 2)
    }
}
