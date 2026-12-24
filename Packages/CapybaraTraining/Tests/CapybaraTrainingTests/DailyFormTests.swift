import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issues #511 and #1091: the day-form suggestion, read from the day's sets so far.
@Suite("DailyForm")
@MainActor
struct DailyFormTests {

    /// The planned 1RM that puts a fresh 5 @ RPE 8 at exactly 100 kg (81.1 % in the table).
    private static let oneRM = 100 / 0.811

    /// A main lift planned 3 × 5 @ RPE 8 with three materialized sets (or `rows`), all open.
    private struct Fixture {
        let container: ModelContainer
        let lift: Exercise
        let planned: PlannedExercise
        var sets: [LoggedSet] { planned.sortedLoggedSets }
    }

    private func makeFixture(
        kind: ExerciseKind = .mainLift, plannedSets: Int = 3, targetRPE: Double = 8, rows: Int = 3
    ) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let lift = Exercise(); lift.name = "Squat"; lift.kind = kind
        context.insert(lift)
        let day = TrainingDay(); context.insert(day)
        let planned = PlannedExercise()
        planned.exercise = lift
        planned.plannedSets = plannedSets
        planned.plannedReps = 5
        planned.targetRPE = targetRPE
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
        for index in 0..<rows {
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

    /// The weight the plan shows for row `index` of a 5 @ RPE 8 row: fresh 100 kg, then lighter
    /// by the general fatigue per set before it (100, 97.5, 95, 95 with a 2.5 kg step).
    private static func planned(_ index: Int, step: Double = 2.5) -> Double? {
        WeightSuggestion.range(oneRM: oneRM, reps: 5, targetRPE: 8, increment: step, priorSets: index)?.mid
    }

    private func suggestion(_ fixture: Fixture, excluding: Set<UUID> = []) -> DailyForm.Suggestion? {
        DailyForm.suggestion(for: fixture.planned, oneRM: Self.oneRM, stepKg: 2.5, excluding: excluding) { set in
            Self.planned(set.setIndex, step: fixture.lift.weightStepKg ?? 2.5)
        }
    }

    @Test("a set clearly harder than planned suggests lighter weights for the open sets")
    func sr_225d84d5_ak_xnmr_harderSuggestsLighter() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 10)
        let result = try #require(suggestion(fixture))
        // The day's level falls by the most one set may move it: 2 %.
        #expect(abs(result.dayLevel - (exp(-0.02) - 1)) < 1e-9)
        // Each open set's own planned weight (97.5 and 95, the later one more tired) moves by it.
        #expect(result.suggestedWeight == WeightSuggestion.rounded(97.5 * exp(-0.02), to: 2.5))
        #expect(result.suggestedWeight == 95)
        #expect(result.plannedWeight == 97.5)
        #expect(!result.isHeavier)
        #expect(result.nextSetID == fixture.sets[1].id)
        #expect(Set(result.weights.keys) == [fixture.sets[1].id, fixture.sets[2].id])
        #expect(result.weights[fixture.sets[2].id] == 92.5)
        #expect(result.loggedRPE == 10)
        #expect(result.targetRPE == 8)
        #expect(result.measuredSets == 1)
    }

    @Test("sets clearly easier than planned suggest a heavier weight")
    func sr_225d84d5_ak_xnmr_easierSuggestsHeavier() throws {
        let fixture = try makeFixture()
        // An easy set says less (more reps in reserve): one alone doesn't move a rounded weight …
        log(fixture.sets[0], weight: 100, rpe: 6)
        #expect(suggestion(fixture) == nil)
        // … a second one does.
        log(fixture.sets[1], weight: 97.5, rpe: 6)
        let result = try #require(suggestion(fixture))
        #expect(result.isHeavier)
        #expect(result.nextSetID == fixture.sets[2].id)
        #expect(result.suggestedWeight == 97.5)
        #expect(result.plannedWeight == 95)
    }

    @Test("a set lifted exactly as planned moves nothing, whatever the planned weight")
    func sr_225d84d5_ak_xnmr_asPlannedIsQuiet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 8)
        #expect(suggestion(fixture) == nil)
        #expect(DailyForm.dayLevel(for: fixture.planned, curve: .standard, step: 2.5) { _ in 100 }.level == 0)
        // An explicit plan weight far from what the 1RM gives: lifted as planned, still quiet.
        let heavy = try makeFixture()
        log(heavy.sets[0], weight: 130, rpe: 8)
        #expect(DailyForm.suggestion(for: heavy.planned, oneRM: Self.oneRM, stepKg: 2.5) { _ in 130 } == nil)
    }

    @Test("the suggestion rounds to the exercise's own weight step")
    func sr_225d84d5_ak_xnmr_roundsToOwnStep() throws {
        let fixture = try makeFixture()
        fixture.lift.weightStepKg = 5
        // Planned 100, 100, 95 on the 5 kg grid: one hard set moves no rounded weight, two do.
        log(fixture.sets[0], weight: 100, rpe: 10)
        #expect(suggestion(fixture) == nil)
        log(fixture.sets[1], weight: 100, rpe: 10)
        let result = try #require(suggestion(fixture))
        #expect(result.suggestedWeight == 90)
        for weight in result.weights.values {
            let multiple = weight / 5
            #expect(abs(multiple - multiple.rounded()) < 1e-9)
        }
    }

    @Test("one RPE point off moves the day too little to change a rounded weight: nothing is suggested")
    func sr_225d84d5_ak_x968_sameRoundedWeightIsQuiet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 9)
        #expect(suggestion(fixture) == nil)
    }

    @Test("a set that says nothing about the max suggests nothing")
    func sr_225d84d5_ak_x968_unreliableSetIsQuiet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 60, reps: 13, rpe: 9)
        #expect(suggestion(fixture) == nil)
    }

    @Test("no RPE, accessories, gym-added exercises, rows without RPE and no open sets suggest nothing")
    func sr_225d84d5_ak_x968_gates() throws {
        let noRPE = try makeFixture()
        log(noRPE.sets[0], weight: 100, rpe: nil)
        #expect(suggestion(noRPE) == nil)

        let accessory = try makeFixture(kind: .accessory)
        log(accessory.sets[0], weight: 100, rpe: 10)
        #expect(suggestion(accessory) == nil)

        let gymAdded = try makeFixture(plannedSets: 0)
        log(gymAdded.sets[0], weight: 100, rpe: 10)
        #expect(suggestion(gymAdded) == nil)

        let rowWithoutRPE = try makeFixture(targetRPE: 0)
        log(rowWithoutRPE.sets[0], weight: 100, rpe: 10)
        #expect(suggestion(rowWithoutRPE) == nil)

        let allDone = try makeFixture()
        for set in allDone.sets { log(set, weight: 100, rpe: 10) }
        #expect(suggestion(allDone) == nil)

        let noOneRM = try makeFixture()
        log(noOneRM.sets[0], weight: 100, rpe: 10)
        #expect(DailyForm.suggestion(for: noOneRM.planned, oneRM: nil, stepKg: 2.5) { _ in 100 } == nil)
    }

    @Test("sets the athlete adjusted by hand are left out")
    func sr_225d84d5_ak_x968_adjustedSetsExcluded() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 10)
        let result = try #require(suggestion(fixture, excluding: [fixture.sets[1].id]))
        #expect(result.nextSetID == fixture.sets[2].id)
        #expect(result.weights[fixture.sets[1].id] == nil)

        let both = try makeFixture()
        log(both.sets[0], weight: 100, rpe: 10)
        #expect(suggestion(both, excluding: [both.sets[1].id, both.sets[2].id]) == nil)
    }

    @Test("one much harder set lowers the day by at most 2 %; a second one that says the same lowers it further")
    func sr_225d84d5_ak_pnhr_dampedPerSet() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 10)
        let first = try #require(suggestion(fixture))
        #expect(first.dayLevel >= exp(-DailyForm.maximumMovePerSet) - 1 - 1e-9)

        log(fixture.sets[1], weight: 97.5, rpe: 10)
        let second = try #require(suggestion(fixture))
        #expect(second.measuredSets == 2)
        #expect(second.dayLevel < first.dayLevel)
        #expect(second.dayLevel >= exp(-2 * DailyForm.maximumMovePerSet) - 1 - 1e-9)
        #expect(second.nextSetID == fixture.sets[2].id)
        #expect(second.suggestedWeight == 92.5)

        // A weak set followed by one as planned brings the day back towards the plan.
        let mixed = try makeFixture()
        log(mixed.sets[0], weight: 100, rpe: 10)
        log(mixed.sets[1], weight: 97.5, rpe: 8)
        let level = DailyForm.dayLevel(for: mixed.planned, curve: .standard, step: 2.5) { Self.planned($0.setIndex) }
        #expect(level.measured == 2)
        #expect(level.level > -DailyForm.maximumMovePerSet)
    }

    @Test("taking it stages the weights on the open sets only and records the answer")
    func sr_225d84d5_ak_bvt7_applyStagesOpenSets() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 10)
        let result = try #require(suggestion(fixture))
        #expect(fixture.planned.dailyFormDecision == nil)
        let model = TrainingSessionModel()
        model.applyDailyForm(result, exercise: fixture.planned) { _ in nil }

        #expect(model.pending[fixture.sets[0].id] == nil)
        #expect(model.pending[fixture.sets[1].id]?.weight == result.suggestedWeight)
        #expect(model.pending[fixture.sets[2].id]?.weight == result.weights[fixture.sets[2].id])
        // Staged, not adjusted by hand: a later suggestion may move them again.
        #expect(model.touched.isEmpty)
        #expect(fixture.planned.dailyFormDecision == .accepted)
        #expect(fixture.planned.dailyFormDecisionRawValue == "accepted")
        // The plan itself is untouched.
        #expect(fixture.planned.plannedWeightManual == nil)

        // A set the athlete set by hand keeps its own value.
        let touchedFixture = try makeFixture()
        log(touchedFixture.sets[0], weight: 100, rpe: 10)
        let touchedResult = try #require(suggestion(touchedFixture))
        let touchedModel = TrainingSessionModel()
        touchedModel.setWeight(90, set: touchedFixture.sets[2], exercise: touchedFixture.planned, suggestion: nil)
        touchedModel.applyDailyForm(touchedResult, exercise: touchedFixture.planned) { _ in nil }
        #expect(touchedModel.pending[touchedFixture.sets[2].id]?.weight == 90)
    }

    @Test("a taken suggestion stays quiet until a later set moves the weight again")
    func sr_225d84d5_ak_bvt7_takenHintsAgainOnlyWhenMoved() throws {
        let fixture = try makeFixture(plannedSets: 4, rows: 4)
        log(fixture.sets[0], weight: 100, rpe: 10)
        let model = TrainingSessionModel()
        let planned: (LoggedSet) -> Double? = { Self.planned($0.setIndex) }
        func hint() -> DailyForm.Suggestion? {
            model.dailyForm(for: fixture.planned, oneRM: Self.oneRM, stepKg: 2.5, plannedWeight: planned)
        }
        let result = try #require(hint())
        model.applyDailyForm(result, exercise: fixture.planned) { _ in nil }
        #expect(model.pending[fixture.sets[3].id]?.weight == 92.5)
        #expect(hint() == nil)

        // The second set at the staged weight is as hard again: the day falls further, but the
        // rounded weights of the open sets stay, so it stays quiet.
        log(fixture.sets[1], weight: 95, rpe: 10)
        #expect(hint() == nil)
        // A third one moves the last set's weight: it hints again, against the staged weight.
        log(fixture.sets[2], weight: 92.5, rpe: 10)
        let again = try #require(hint())
        #expect(again.nextSetID == fixture.sets[3].id)
        #expect(again.plannedWeight == 92.5)
        #expect(again.suggestedWeight == 90)
        #expect(again.measuredSets == 3)
    }

    @Test("a dismissed suggestion stays hidden for the rest of the exercise")
    func sr_225d84d5_ak_bvt7_dismissedStaysHidden() throws {
        let fixture = try makeFixture()
        log(fixture.sets[0], weight: 100, rpe: 10)
        let model = TrainingSessionModel()
        let planned: (LoggedSet) -> Double? = { Self.planned($0.setIndex) }
        #expect(model.dailyForm(for: fixture.planned, oneRM: Self.oneRM, stepKg: 2.5, plannedWeight: planned) != nil)
        model.dismissDailyForm(for: fixture.planned)
        #expect(fixture.planned.dailyFormDecision == .dismissed)
        #expect(model.pending.isEmpty)
        #expect(model.dailyForm(for: fixture.planned, oneRM: Self.oneRM, stepKg: 2.5, plannedWeight: planned) == nil)

        log(fixture.sets[1], weight: 97.5, rpe: 10)
        #expect(model.dailyForm(for: fixture.planned, oneRM: Self.oneRM, stepKg: 2.5, plannedWeight: planned) == nil)

        fixture.planned.dailyFormDecisionRawValue = "bogus"
        #expect(fixture.planned.dailyFormDecision == nil)
    }
}
