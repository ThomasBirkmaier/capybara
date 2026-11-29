import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #511: the day-form suggestion after the first working set.
@Suite("DailyForm")
@MainActor
struct DailyFormTests {

    /// A main lift planned 3 × 5 @ RPE 8 with three materialized sets, all open.
    private struct Fixture {
        let container: ModelContainer
        let lift: Exercise
        let planned: PlannedExercise
        var sets: [LoggedSet] { planned.sortedLoggedSets }
    }

    private func makeFixture(kind: ExerciseKind = .mainLift, plannedSets: Int = 3) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let lift = Exercise(); lift.name = "Squat"; lift.kind = kind
        context.insert(lift)
        let day = TrainingDay(); context.insert(day)
        let planned = PlannedExercise()
        planned.exercise = lift
        planned.plannedSets = plannedSets
        planned.plannedReps = 5
        planned.targetRPE = 8
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
        for index in 0..<3 {
            let set = LoggedSet()
            set.setIndex = index
            set.exercise = planned
            planned.loggedSets.append(set)
            context.insert(set)
        }
        return Fixture(container: container, lift: lift, planned: planned)
    }

    private func log(_ set: LoggedSet, weight: Double, reps: Int = 5, rpe: Double?) {
        set.weight = weight
        set.reps = reps
        set.rpe = rpe
        set.completedAt = Date()
    }

    private func suggestion(_ fixture: Fixture, planned: Double = 100) -> DailyForm.Suggestion? {
        DailyForm.suggestion(for: fixture.planned, stepKg: 2.5) { _ in planned }
    }

    @Test("a first set clearly harder than planned suggests a lighter weight for the open sets")
    func sr_225d84d5_ak_xnmr_harderSuggestsLighter() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let result = try #require(suggestion(fixture))
        let estimate = try #require(OneRepMax.estimated(weight: 100, reps: 5, rpe: 9))
        let expected = try #require(
            WeightSuggestion.range(oneRM: estimate, reps: 5, targetRPE: 8, increment: 2.5)?.mid
        )
        #expect(result.suggestedWeight == expected)
        #expect(result.suggestedWeight < 100)
        #expect(!result.isHeavier)
        #expect(result.nextSetID == fixture.sets[1].id)
        #expect(Set(result.weights.keys) == [fixture.sets[1].id, fixture.sets[2].id])
        #expect(result.loggedRPE == 9)
        #expect(result.targetRPE == 8)
    }

    @Test("a first set clearly easier than planned suggests a heavier weight")
    func sr_225d84d5_ak_xnmr_easierSuggestsHeavier() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 7)
        let result = try #require(suggestion(fixture))
        #expect(result.isHeavier)
        #expect(result.suggestedWeight > 100)
    }

    @Test("a deviation below one RPE point suggests nothing")
    func sr_225d84d5_ak_x968_smallDeviationIsQuiet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 8.5)
        #expect(suggestion(fixture) == nil)
    }

    @Test("a first set failing the e1RM rule suggests nothing")
    func sr_225d84d5_ak_x968_unreliableSetIsQuiet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 60, reps: 12, rpe: 9)
        #expect(suggestion(fixture) == nil)
    }

    @Test("no RPE, accessories, gym-added exercises and no open sets suggest nothing")
    func sr_225d84d5_ak_x968_gates() throws {
        let noRPE = try makeFixture()
        log(noRPE.sets[0], weight: 100, rpe: nil)
        #expect(suggestion(noRPE) == nil)

        let accessory = try makeFixture(kind: .accessory)
        log(accessory.sets[0], weight: 100, rpe: 9)
        #expect(suggestion(accessory) == nil)

        let gymAdded = try makeFixture(plannedSets: 0)
        log(gymAdded.sets[0], weight: 100, rpe: 9)
        #expect(suggestion(gymAdded) == nil)

        let allDone = try makeFixture()
        for set in allDone.sets { log(set, weight: 100, rpe: 9) }
        #expect(suggestion(allDone) == nil)
    }

    @Test("nothing to suggest when the rounded weight equals what's planned")
    func sr_225d84d5_ak_x968_samePlannedWeightIsQuiet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let suggested = try #require(suggestion(fixture)).suggestedWeight
        #expect(suggestion(fixture, planned: suggested) == nil)
    }

    @Test("an estimate pointing against the RPE (off-plan weight) suggests nothing")
    func sr_225d84d5_ak_x968_contradictoryDirectionIsQuiet() throws {
        let fixture = try makeFixture()
        // Harder than planned, but lifted far above plan: the estimate would go heavier.
        log(fixture.sets[0], weight: 130, rpe: 9)
        #expect(suggestion(fixture, planned: 100) == nil)
    }

    @Test("sets the athlete adjusted by hand are left out")
    func sr_225d84d5_ak_x968_adjustedSetsExcluded() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let result = try #require(
            DailyForm.suggestion(for: fixture.planned, stepKg: 2.5, excluding: [fixture.sets[1].id]) { _ in 100 }
        )
        #expect(result.nextSetID == fixture.sets[2].id)
        #expect(result.weights[fixture.sets[1].id] == nil)
    }

    @Test("the suggestion rounds to the exercise's own weight step")
    func sr_225d84d5_ak_xnmr_roundsToOwnStep() throws {
        let fixture = try makeFixture()
        fixture.lift.weightStepKg = 5
        log(fixture.sets[0], weight: 100, rpe: 9)
        let result = try #require(suggestion(fixture, planned: 1_000))
        let multiple = result.suggestedWeight / 5
        #expect(abs(multiple - multiple.rounded()) < 1e-9)
    }

    @Test("taking it stages the weights on the open sets only and retires the hint")
    func sr_225d84d5_ak_bvt7_applyStagesOpenSets() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let result = try #require(suggestion(fixture))
        let model = TrainingSessionModel()
        model.applyDailyForm(result, exercise: fixture.planned) { _ in nil }

        #expect(model.pending[fixture.sets[0].id] == nil)
        #expect(model.pending[fixture.sets[1].id]?.weight == result.suggestedWeight)
        #expect(model.pending[fixture.sets[2].id]?.weight == result.weights[fixture.sets[2].id])
        #expect(model.dailyFormResolved.contains(fixture.planned.id))

        let touchedFixture = try makeFixture()
        log(touchedFixture.sets[0], weight: 100, rpe: 9)
        let touchedResult = try #require(suggestion(touchedFixture))
        let touchedModel = TrainingSessionModel()
        touchedModel.setWeight(90, set: touchedFixture.sets[2], exercise: touchedFixture.planned, suggestion: nil)
        touchedModel.applyDailyForm(touchedResult, exercise: touchedFixture.planned) { _ in nil }
        #expect(touchedModel.pending[touchedFixture.sets[2].id]?.weight == 90)
        // The plan itself is untouched.
        #expect(fixture.planned.plannedWeightManual == nil)
    }

    @Test("taking or dismissing records the answer on the exercise")
    func sr_225d84d5_ak_bvt7_answerIsRecorded() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let result = try #require(suggestion(fixture))
        #expect(fixture.planned.dailyFormDecision == nil)
        TrainingSessionModel().applyDailyForm(result, exercise: fixture.planned) { _ in nil }
        #expect(fixture.planned.dailyFormDecision == .accepted)
        #expect(fixture.planned.dailyFormDecisionRawValue == "accepted")

        let other = try makeFixture()
        TrainingSessionModel().dismissDailyForm(for: other.planned)
        #expect(other.planned.dailyFormDecision == .dismissed)
        other.planned.dailyFormDecisionRawValue = "bogus"
        #expect(other.planned.dailyFormDecision == nil)
    }

    @Test("after a relaunch a taken suggestion stages the same weights again")
    func sr_225d84d5_ak_bvt7_restoreAcceptedRestagesWeights() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let result = try #require(suggestion(fixture))
        TrainingSessionModel().applyDailyForm(result, exercise: fixture.planned) { _ in nil }

        // A fresh screen model, as after a relaunch: nothing pending in memory.
        let relaunched = TrainingSessionModel()
        relaunched.restoreDailyForm(
            for: fixture.planned, stepKg: 2.5, plannedWeight: { _ in 100 }, suggestion: { _ in nil }
        )
        #expect(relaunched.pending[fixture.sets[1].id]?.weight == result.weights[fixture.sets[1].id])
        #expect(relaunched.pending[fixture.sets[2].id]?.weight == result.weights[fixture.sets[2].id])
        #expect(relaunched.pending[fixture.sets[0].id] == nil)
        #expect(relaunched.dailyFormResolved.contains(fixture.planned.id))

        // Runs once: a hand edit made afterwards is not overwritten by a second pass.
        relaunched.setWeight(90, set: fixture.sets[2], exercise: fixture.planned, suggestion: nil)
        relaunched.restoreDailyForm(
            for: fixture.planned, stepKg: 2.5, plannedWeight: { _ in 100 }, suggestion: { _ in nil }
        )
        #expect(relaunched.pending[fixture.sets[2].id]?.weight == 90)
    }

    @Test("after a relaunch a dismissed suggestion stays hidden and stages nothing")
    func sr_225d84d5_ak_bvt7_restoreDismissedStagesNothing() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        TrainingSessionModel().dismissDailyForm(for: fixture.planned)

        let relaunched = TrainingSessionModel()
        relaunched.restoreDailyForm(
            for: fixture.planned, stepKg: 2.5, plannedWeight: { _ in 100 }, suggestion: { _ in nil }
        )
        #expect(relaunched.pending.isEmpty)
        #expect(relaunched.dailyFormResolved.contains(fixture.planned.id))
    }

    @Test("an unanswered suggestion is not restored")
    func sr_225d84d5_ak_bvt7_restoreUnansweredIsNoOp() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        let model = TrainingSessionModel()
        model.restoreDailyForm(
            for: fixture.planned, stepKg: 2.5, plannedWeight: { _ in 100 }, suggestion: { _ in nil }
        )
        #expect(model.pending.isEmpty)
        #expect(!model.dailyFormResolved.contains(fixture.planned.id))
    }
}
