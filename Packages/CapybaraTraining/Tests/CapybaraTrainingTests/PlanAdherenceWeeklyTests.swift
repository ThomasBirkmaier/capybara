import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The RPE deviation per week of the block, split into main lifts with variations and
/// accessories (issue #949), for the line chart on the Progress tab's "Running block" card.
@Suite("PlanAdherence weekly RPE")
@MainActor
struct PlanAdherenceWeeklyTests {

    private struct Store {
        var container: ModelContainer
        var block: TrainingBlock
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        let container = try TestSchema.makeContainer()
        let block = TrainingBlock()
        container.mainContext.insert(block)
        return Store(container: container, block: block)
    }

    private func makeWeek(_ name: String, order: Int, store: Store, deload: Bool = false) -> TrainingCycle {
        let cycle = TrainingCycle()
        cycle.name = name
        cycle.sortOrder = order
        cycle.isDeload = deload ? true : nil
        store.context.insert(cycle)
        cycle.block = store.block
        return cycle
    }

    private func makeExercise(_ name: String, kind: ExerciseKind, store: Store) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        store.context.insert(exercise)
        return exercise
    }

    private func makeDay(
        _ week: TrainingCycle?, day: Int, status: TrainingDayStatus = .completed, store: Store
    ) -> TrainingDay {
        let trainingDay = TrainingDay()
        trainingDay.date = Date(timeIntervalSince1970: Double(day) * 86_400)
        trainingDay.status = status
        store.context.insert(trainingDay)
        trainingDay.cycle = week
        return trainingDay
    }

    /// A slot of `exercise` planned at `planned` RPE for as many sets as `logged` has entries,
    /// each logged at its RPE (nil = no RPE logged).
    @discardableResult
    private func slot(
        _ exercise: Exercise, planned: Double, logged: [Double?], on day: TrainingDay, store: Store
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.plannedSets = logged.count
        slot.plannedReps = 5
        slot.targetRPE = planned
        slot.sortOrder = day.exercises.count
        store.context.insert(slot)
        slot.day = day
        for (index, rpe) in logged.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = 5
            set.weight = 50
            set.rpe = rpe
            set.completedAt = Date()
            store.context.insert(set)
            set.exercise = slot
        }
        return slot
    }

    private func close(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 1e-9
    }

    @Test("Main lifts and variations count for main, accessories for accessories, as plain means")
    func sr_383278de_ak_hc8b_groupsAndMeans() throws {
        let store = try makeStore()
        let week = makeWeek("W1", order: 0, store: store)
        let bench = makeExercise("Bench Press", kind: .mainLift, store: store)
        let pinPress = makeExercise("Pin Press", kind: .variation, store: store)
        let raise = makeExercise("Lateral Raise", kind: .accessory, store: store)
        let day = makeDay(week, day: 1, store: store)
        slot(bench, planned: 6.5, logged: [6.5, 7, 8], on: day, store: store)   // +0, +0.5, +1.5
        slot(pinPress, planned: 6.5, logged: [7], on: day, store: store)        // +0.5
        slot(raise, planned: 8, logged: [8.5, 9], on: day, store: store)        // +0.5, +1

        let weeks = PlanAdherence.weeklyRPE(days: [day], cycles: [week])
        #expect(weeks.count == 1)
        #expect(close(weeks[0].main, 2.5 / 4))
        #expect(weeks[0].mainSets == 4)
        #expect(close(weeks[0].accessory, 0.75))
        #expect(weeks[0].accessorySets == 2)
        #expect(weeks[0].name == "W1")
    }

    @Test("Warm-ups, sets without a logged RPE, rides and planned days don't count")
    func sr_383278de_ak_m4fh_leftOut() throws {
        let store = try makeStore()
        let week = makeWeek("W1", order: 0, store: store)
        let squat = makeExercise("Squat", kind: .mainLift, store: store)
        let warmUp = makeExercise("Warm-up", kind: .warmUp, store: store)
        let trained = makeDay(week, day: 1, store: store)
        slot(squat, planned: 7, logged: [8, nil], on: trained, store: store)   // only +1 counts
        slot(warmUp, planned: 5, logged: [9], on: trained, store: store)
        let ride = makeDay(week, day: 2, store: store)
        ride.sessionType = .cycling
        slot(squat, planned: 7, logged: [10], on: ride, store: store)
        let planned = makeDay(week, day: 3, status: .planned, store: store)
        slot(squat, planned: 7, logged: [10], on: planned, store: store)

        let weeks = PlanAdherence.weeklyRPE(days: [trained, ride, planned], cycles: [week])
        #expect(close(weeks[0].main, 1))
        #expect(weeks[0].mainSets == 1)
        #expect(weeks[0].accessory == nil)
        #expect(weeks[0].accessorySets == 0)
    }

    @Test("A substituted slot counts for the group of the exercise done")
    func sr_383278de_ak_kncc_substitutionCountsForDoneExercise() throws {
        let store = try makeStore()
        let week = makeWeek("W1", order: 0, store: store)
        let bench = makeExercise("Bench Press", kind: .mainLift, store: store)
        let pushUp = makeExercise("Push-Up", kind: .accessory, store: store)
        let day = makeDay(week, day: 1, store: store)
        let swapped = slot(bench, planned: 7, logged: [8], on: day, store: store)
        swapped.loggedExercise = pushUp

        let weeks = PlanAdherence.weeklyRPE(days: [day], cycles: [week])
        #expect(weeks[0].main == nil)
        #expect(close(weeks[0].accessory, 1))
    }

    @Test("A group without rated sets has no value; weeks keep the block's order after a move")
    func sr_383278de_ak_kg9w_gapsAndOrder() throws {
        let store = try makeStore()
        let first = makeWeek("W1", order: 0, store: store)
        let second = makeWeek("W2", order: 1, store: store)
        let deload = makeWeek("Deload", order: 2, store: store, deload: true)
        let squat = makeExercise("Squat", kind: .mainLift, store: store)
        let row = makeExercise("Row", kind: .accessory, store: store)
        // W2's day was moved before W1's.
        let early = makeDay(second, day: 1, store: store)
        slot(squat, planned: 7, logged: [7.5], on: early, store: store)
        let late = makeDay(first, day: 5, store: store)
        slot(row, planned: 8, logged: [7.5], on: late, store: store)

        let weeks = PlanAdherence.weeklyRPE(days: [early, late], cycles: [first, second, deload])
        #expect(weeks.map(\.name) == ["W1", "W2", "Deload"])
        #expect(weeks[0].main == nil)
        #expect(close(weeks[0].accessory, -0.5))
        #expect(close(weeks[1].main, 0.5))
        #expect(weeks[1].accessory == nil)
        #expect(weeks[2].main == nil && weeks[2].accessory == nil)
        #expect(weeks.map(\.isDeload) == [false, false, true])
    }

    @Test("A day without a week counts in the block's mean but in no week")
    func sr_383278de_ak_t4bd_dayWithoutWeek() throws {
        let store = try makeStore()
        let week = makeWeek("W1", order: 0, store: store)
        let squat = makeExercise("Squat", kind: .mainLift, store: store)
        let inWeek = makeDay(week, day: 1, store: store)
        slot(squat, planned: 7, logged: [7], on: inWeek, store: store)
        let loose = makeDay(nil, day: 2, store: store)
        slot(squat, planned: 7, logged: [9], on: loose, store: store)

        let weeks = PlanAdherence.weeklyRPE(days: [inWeek, loose], cycles: [week])
        #expect(close(weeks[0].main, 0))
        #expect(weeks[0].mainSets == 1)
        #expect(close(PlanAdherence.summary(days: [inWeek, loose]).rpeDeviation, 1))
    }
}
