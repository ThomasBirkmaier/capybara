import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #510: an exercise's own weight step. Unset ⇒ the athlete's global step; set ⇒ every
/// working-weight suggestion for that exercise rounds to it.
@Suite("Exercise weight step")
@MainActor
struct ExerciseWeightStepTests {

    // MARK: - Resolution

    @Test("nil or non-positive own step falls back to the global step")
    func sr_cb13556d_ak_hszk_fallsBackToGlobal() {
        let exercise = Exercise()
        #expect(exercise.resolvedWeightStepKg(global: 2.5) == 2.5)
        exercise.weightStepKg = 0
        #expect(exercise.resolvedWeightStepKg(global: 2.5) == 2.5)
        exercise.weightStepKg = -1
        #expect(exercise.resolvedWeightStepKg(global: 2.5) == 2.5)
    }

    @Test("an own step wins over the global step")
    func sr_cb13556d_ak_hszk_ownStepWins() {
        let exercise = Exercise()
        exercise.weightStepKg = 1
        #expect(exercise.resolvedWeightStepKg(global: 2.5) == 1)
    }

    // MARK: - Suggestions

    /// A main lift with a 100 kg snapshot 1RM, planned 3 × 5 @ RPE 8 on a day. Holds the container
    /// so the models stay alive for the whole test.
    private struct Fixture {
        let container: ModelContainer
        let lift: Exercise
        let snapshot: StrengthSnapshot
        let planned: PlannedExercise
    }

    private func makeFixture() throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); context.insert(profile)
        let lift = Exercise(); lift.name = "Machine Press"; lift.kind = .mainLift; lift.profile = profile
        context.insert(lift)
        let snapshot = StrengthSnapshot(); snapshot.oneRepMaxes = [lift.id: 100]; snapshot.profile = profile
        context.insert(snapshot)
        let day = TrainingDay(); context.insert(day)
        let planned = PlannedExercise()
        planned.exercise = lift
        planned.plannedSets = 3
        planned.plannedReps = 5
        planned.targetRPE = 8
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
        return Fixture(container: container, lift: lift, snapshot: snapshot, planned: planned)
    }

    private func range(_ fixture: Fixture, allMetrics: [Exercise]? = nil) -> WeightSuggestion.Range? {
        SessionSuggestions.range(
            for: fixture.planned, plan: fixture.planned.baseSetPlan,
            allMetrics: allMetrics ?? [fixture.lift], snapshot: fixture.snapshot,
            block: nil, increment: 2.5
        )
    }

    @Test("without an own step the suggestion rounds to the global step")
    func sr_cb13556d_ak_hszk_suggestionUsesGlobalStep() throws {
        let fixture = try makeFixture()
        let expected = WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: 2.5)
        #expect(range(fixture) == expected)
    }

    @Test("with an own step every value of the suggestion lands on that step")
    func sr_cb13556d_ak_hszk_suggestionUsesOwnStep() throws {
        let fixture = try makeFixture()
        for step in [0.5, 1, 5] {
            fixture.lift.weightStepKg = step
            let expected = WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: step)
            let actual = try #require(range(fixture))
            #expect(actual == expected)
            for value in [actual.min, actual.mid, actual.max] {
                let multiple = value / step
                #expect(abs(multiple - multiple.rounded()) < 1e-9)
            }
        }
    }

    @Test("a substituted exercise's own step governs the slot")
    func sr_cb13556d_ak_hq3x_substituteStepGoverns() throws {
        let fixture = try makeFixture()
        let container = fixture.container
        let substitute = Exercise(); substitute.name = "Hammer Press"; substitute.kind = .mainLift
        substitute.weightStepKg = 5
        container.mainContext.insert(substitute)
        fixture.snapshot.oneRepMaxes = [fixture.lift.id: 100, substitute.id: 100]
        fixture.planned.loggedExercise = substitute
        let expected = WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: 5)
        #expect(range(fixture, allMetrics: [fixture.lift, substitute]) == expected)
    }

    @Test("planned tonnage rounds with the exercise's own step, like the suggestion")
    func sr_cb13556d_ak_qf1q_tonnageUsesOwnStep() throws {
        let fixture = try makeFixture()
        fixture.lift.weightStepKg = 5
        // Each set after the ones before it (issue #1091), every one on the 5 kg grid.
        let mids = try (0..<3).map {
            try #require(WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8, increment: 5, priorSets: $0)?.mid)
        }
        let tonnage = TonnageDistribution.plannedTonnage(
            fixture.planned, allMetrics: [fixture.lift], snapshot: fixture.snapshot, increment: 2.5
        )
        #expect(tonnage == mids.reduce(0.0) { $0 + 5 * $1 })
    }

    // MARK: - Picker choices

    @Test("a stored step reads back as its option in the unit it was picked in")
    func sr_cb13556d_ak_rfsr_choiceRoundTrip() {
        for unit in UnitSystem.allCases {
            for option in unit.exerciseWeightStepOptions {
                #expect(unit.exerciseWeightStepChoice(forStoredKg: unit.toKg(option)) == option)
            }
        }
    }

    @Test("unset, non-positive or off-list steps read as no choice")
    func sr_cb13556d_ak_rfsr_choiceEdgeCases() {
        #expect(UnitSystem.kg.exerciseWeightStepChoice(forStoredKg: nil) == nil)
        #expect(UnitSystem.kg.exerciseWeightStepChoice(forStoredKg: 0) == nil)
        #expect(UnitSystem.kg.exerciseWeightStepChoice(forStoredKg: 3) == nil)
        // 2.5 kg viewed in lb is ≈ 5.51 lb — not an lb option.
        #expect(UnitSystem.lb.exerciseWeightStepChoice(forStoredKg: 2.5) == nil)
    }
}
