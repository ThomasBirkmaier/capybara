import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #523: a `.time` exercise starts from its own last performed hold instead of a global
/// "Default hold time" setting.
@Suite("HoldSeed")
@MainActor
struct HoldSeedTests {

    private func makeHold(_ name: String, context: ModelContext) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = .stretch
        exercise.load = .bodyweight
        exercise.target = .time
        context.insert(exercise)
        return exercise
    }

    @discardableResult
    private func makeSlot(
        _ exercise: Exercise, substitute: Exercise? = nil, context: ModelContext
    ) -> PlannedExercise {
        let block = TrainingBlock()
        context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block
        context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle
        context.insert(day)
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.loggedExercise = substitute
        slot.day = day
        day.exercises.append(slot)
        context.insert(slot)
        return slot
    }

    private func logHold(_ slot: PlannedExercise, seconds: Double?, at date: Date, context: ModelContext) {
        let set = LoggedSet()
        set.setIndex = slot.loggedSets.count
        set.durationSeconds = seconds
        set.completedAt = date
        set.exercise = slot
        slot.loggedSets.append(set)
        context.insert(set)
    }

    @Test("Without any performed hold the seed is 30 s")
    func sr_255d032c_ak_gftk_fallsBackWithoutHistory() throws {
        let container = try TestSchema.makeContainer()
        let plank = makeHold("Plank", context: container.mainContext)
        makeSlot(plank, context: container.mainContext)

        #expect(plank.lastHoldSeconds() == nil)
        #expect(plank.holdSeedSeconds == Exercise.fallbackHoldSeconds)
    }

    @Test("The most recently completed hold wins, unperformed rows don't count")
    func sr_255d032c_ak_gftk_latestPerformedHoldWins() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let plank = makeHold("Plank", context: context)
        let older = makeSlot(plank, context: context)
        let newer = makeSlot(plank, context: context)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        logHold(older, seconds: 60, at: start, context: context)
        logHold(newer, seconds: 45, at: start.addingTimeInterval(86_400), context: context)
        logHold(newer, seconds: 0, at: start.addingTimeInterval(90_000), context: context)

        #expect(plank.lastHoldSeconds() == 45)
        #expect(plank.holdSeedSeconds == 45)
    }

    @Test("A substitution counts for the exercise actually performed")
    func sr_255d032c_ak_gftk_substitutionCountsForPerformedExercise() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let plank = makeHold("Plank", context: context)
        let hollow = makeHold("Hollow hold", context: context)
        let slot = makeSlot(plank, substitute: hollow, context: context)
        logHold(slot, seconds: 40, at: .now, context: context)

        #expect(plank.lastHoldSeconds() == nil)
        #expect(hollow.lastHoldSeconds() == 40)
    }

    @Test("The day being trained doesn't count, so a short first set leaves the target alone")
    func sr_255d032c_ak_gftk_excludedDayDoesNotCount() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let plank = makeHold("Plank", context: context)
        let lastWeek = makeSlot(plank, context: context)
        let today = makeSlot(plank, context: context)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        logHold(lastWeek, seconds: 60, at: start, context: context)
        logHold(today, seconds: 20, at: start.addingTimeInterval(7 * 86_400), context: context)

        #expect(plank.lastHoldSeconds() == 20)
        #expect(plank.lastHoldSeconds(excludingDay: today.day) == 60)
    }

    @Test("A session's open hold set starts from the exercise's last hold")
    func sr_255d032c_ak_gftk_sessionSeedsFromLastHold() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let plank = makeHold("Plank", context: context)
        let lastWeek = makeSlot(plank, context: context)
        logHold(lastWeek, seconds: 50, at: Date(timeIntervalSince1970: 1_800_000_000), context: context)
        let today = makeSlot(plank, context: context)
        let open = LoggedSet()
        open.exercise = today
        today.loggedSets.append(open)
        context.insert(open)

        let model = TrainingSessionModel()
        model.defaultHoldSeconds = 45
        #expect(model.pendingValues(for: open, exercise: today, suggestion: nil).durationSeconds == 50)
    }
}
