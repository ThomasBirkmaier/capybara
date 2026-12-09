import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #903: the line under a strength day's weekday in the block plan.
@Suite("Strength day summary")
@MainActor
struct StrengthDaySummaryTests {

    /// A strength day planned with `exercises` (name, main lift?) in this order.
    private func makeDay(_ exercises: [(String, Bool)], in context: ModelContext) -> TrainingDay {
        let day = TrainingDay()
        context.insert(day)
        for (index, (name, isMainLift)) in exercises.enumerated() {
            let exercise = Exercise()
            exercise.name = name
            exercise.kind = isMainLift ? .mainLift : .accessory
            context.insert(exercise)
            let planned = PlannedExercise()
            planned.exercise = exercise
            planned.plannedSets = 3
            planned.sortOrder = index
            planned.day = day
            context.insert(planned)
        }
        return day
    }

    @Test("The main lifts in plan order, the accessories left out")
    func sr_f374f4_ak_j5kf_mainLiftsInPlanOrder() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = makeDay([("Squat", true), ("Curls", false), ("Bench Press", true)], in: context)
        #expect(day.strengthSummary == "Squat · Bench Press")
    }

    @Test("At most three main lifts, each once")
    func sr_f374f4_ak_s125_atMostThreeEachOnce() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let four = makeDay(
            [("Squat", true), ("Bench Press", true), ("Deadlift", true), ("Overhead Press", true)], in: context
        )
        #expect(four.strengthSummary == "Squat · Bench Press · Deadlift")
        let twice = makeDay([("Squat", true), ("Bench Press", true), ("Squat", true)], in: context)
        #expect(twice.strengthSummary == "Squat · Bench Press")
    }

    @Test("Without a main lift, the first two exercises")
    func sr_f374f4_ak_s410_firstTwoWithoutMainLift() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = makeDay([("Curls", false), ("Lateral Raise", false), ("Plank", false)], in: context)
        #expect(day.strengthSummary == "Curls · Lateral Raise")
    }

    @Test("A ride and an empty strength day have no line")
    func sr_f374f4_ak_ptmq_emptyForRideAndEmptyDay() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = makeDay([("Squat", true)], in: context)
        ride.sessionType = .cycling
        ride.rideName = "Threshold 3 × 8"
        #expect(ride.strengthSummary.isEmpty)
        let empty = makeDay([], in: context)
        #expect(empty.strengthSummary.isEmpty)
    }
}
