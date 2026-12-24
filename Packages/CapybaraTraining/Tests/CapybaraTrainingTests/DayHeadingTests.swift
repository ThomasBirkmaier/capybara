import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The heading every day page shares (issue #1032): a strength day's name and its chips.
@Suite("DayHeading")
@MainActor
struct DayHeadingTests {

    // MARK: - Name

    @Test("a strength day is named after its main lifts, else Strength")
    func sr_fd9a8b_ak_khxw_nameFromMainLifts() {
        #expect(DayHeading.strengthName(mainLifts: []) == .strength)
        #expect(DayHeading.strengthName(mainLifts: [""]) == .strength)
        #expect(DayHeading.strengthName(mainLifts: ["Squat", "Bench Press"])
            == .lifts(["Squat", "Bench Press"], more: 0))
        // Each lift once, in the order of the day.
        #expect(DayHeading.strengthName(mainLifts: ["Bench Press", "Squat", "Bench Press"])
            == .lifts(["Bench Press", "Squat"], more: 0))
        // At most three, then the number of the rest.
        #expect(DayHeading.strengthName(mainLifts: ["Squat", "Bench Press", "Deadlift", "Overhead Press", "Row"])
            == .lifts(["Squat", "Bench Press", "Deadlift"], more: 2))
    }

    @Test("the name reads only the day's main lifts")
    func sr_fd9a8b_ak_khxw_nameOfADay() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        context.insert(day)
        let squat = exercise("Squat", kind: .mainLift, context: context)
        let curl = exercise("Curl", kind: .accessory, context: context)
        let bench = exercise("Bench Press", kind: .mainLift, context: context)
        add(squat, to: day, order: 0, sets: [], context: context)
        add(curl, to: day, order: 1, sets: [], context: context)
        add(bench, to: day, order: 2, sets: [], context: context)
        #expect(DayHeading.strengthName(of: day) == .lifts(["Squat", "Bench Press"], more: 0))

        let accessoryDay = TrainingDay()
        context.insert(accessoryDay)
        add(curl, to: accessoryDay, order: 0, sets: [], context: context)
        #expect(DayHeading.strengthName(of: accessoryDay) == .strength)
    }

    // MARK: - Chips

    @Test("a planned day counts its exercises and planned sets")
    func sr_fd9a8b_ak_w9zr_plannedFigures() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        context.insert(day)
        let squat = exercise("Squat", kind: .mainLift, context: context)
        let curl = exercise("Curl", kind: .accessory, context: context)
        add(squat, to: day, order: 0, sets: [], planned: 4, context: context)
        add(curl, to: day, order: 1, sets: [], planned: 3, context: context)

        #expect(DayHeading.plannedFigures(of: day, plannedTonnage: 2_400)
            == .init(exercises: 2, sets: 7, tonnage: 2_400, outcome: nil))
        #expect(DayHeading.plannedFigures(of: day, plannedTonnage: 0).tonnage == nil)
    }

    @Test("a trained day counts what was done and says Done or Skipped")
    func sr_fd9a8b_ak_w9zr_trainedFigures() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.status = .completed
        context.insert(day)
        let squat = exercise("Squat", kind: .mainLift, context: context)
        let curl = exercise("Curl", kind: .accessory, context: context)
        let row = exercise("Row", kind: .accessory, context: context)
        add(squat, to: day, order: 0, sets: [(5, 100), (5, 100)], planned: 3, context: context)
        add(curl, to: day, order: 1, sets: [(10, 10)], planned: 3, context: context)
        let skipped = add(row, to: day, order: 2, sets: [], planned: 3, context: context)
        skipped.status = .skipped

        #expect(DayHeading.trainedFigures(of: day) == .init(exercises: 2, sets: 3, tonnage: 1_100, outcome: .done))

        let skippedDay = TrainingDay()
        skippedDay.status = .skipped
        context.insert(skippedDay)
        add(curl, to: skippedDay, order: 0, sets: [], planned: 3, context: context)
        #expect(DayHeading.trainedFigures(of: skippedDay)
            == .init(exercises: 1, sets: 0, tonnage: nil, outcome: .skipped))
    }

    @Test("an exercise skipped halfway keeps its done sets in the chips (review 52)")
    func sr_fd9a8b_ak_w9zr_halfSkippedExerciseKeepsItsSets() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.status = .completed
        context.insert(day)
        let squat = exercise("Squat", kind: .mainLift, context: context)
        let bench = exercise("Bench", kind: .mainLift, context: context)
        add(squat, to: day, order: 0, sets: [(5, 100), (5, 100), (5, 100)], planned: 3, context: context)
        let halfDone = add(bench, to: day, order: 1, sets: [(5, 80), (5, 80)], planned: 4, context: context)
        halfDone.status = .skipped

        #expect(DayHeading.trainedFigures(of: day) == .init(exercises: 2, sets: 5, tonnage: 2_300, outcome: .done))
        #expect(DayHeading.trainedFigures(of: day).tonnage == day.loggedTonnage)
    }

    // MARK: - Helpers

    private func exercise(_ name: String, kind: ExerciseKind, context: ModelContext) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.target = .reps
        exercise.load = .loaded
        context.insert(exercise)
        return exercise
    }

    @discardableResult
    private func add(
        _ exercise: Exercise, to day: TrainingDay, order: Int, sets: [(Int, Double)], planned: Int = 0,
        context: ModelContext
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.sortOrder = order
        slot.plannedSets = planned
        slot.day = day
        day.exercises.append(slot)
        context.insert(slot)
        for (index, entry) in sets.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = entry.0
            set.weight = entry.1
            set.rpe = 7
            set.completedAt = Date(timeIntervalSince1970: Double(index) * 60)
            set.exercise = slot
            context.insert(set)
        }
        return slot
    }
}
