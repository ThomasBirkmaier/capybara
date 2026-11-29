import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #522: the exercise picker's "Recently used" / "In this block" sections, the search with
/// muscle chips, the "Create …" offer, and the three-question quick create.
@Suite("ExercisePicking")
@MainActor
struct ExercisePickingTests {

    private static func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(day) * 86_400)
    }

    private func exercise(_ name: String, shares: [MuscleGroup: Double] = [:], in context: ModelContext) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.muscleShares = shares
        context.insert(exercise)
        return exercise
    }

    /// A block with one cycle; each entry is a day on `date` planning `exercises` in order.
    private func block(
        days: [(date: Int, status: TrainingDayStatus, exercises: [Exercise])], in context: ModelContext
    ) -> TrainingBlock {
        let block = TrainingBlock()
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.block = block
        block.cycles.append(cycle)
        context.insert(cycle)
        for (index, entry) in days.enumerated() {
            let day = TrainingDay()
            day.date = Self.date(entry.date)
            day.sortOrder = index
            day.status = entry.status
            day.cycle = cycle
            cycle.days.append(day)
            context.insert(day)
            for (order, exercise) in entry.exercises.enumerated() {
                let slot = PlannedExercise()
                slot.exercise = exercise
                slot.sortOrder = order
                slot.day = day
                day.exercises.append(slot)
                context.insert(slot)
            }
        }
        return block
    }

    // MARK: - Recently used

    @Test("recently used: performed exercises newest first, unperformed left out, capped")
    func sr_dcc62e13_ak_hcb6_recentlyUsed() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", in: context)
        let bench = exercise("Bench", in: context)
        let row = exercise("Row", in: context)
        let curl = exercise("Curl", in: context)
        _ = block(days: [
            (date: 1, status: .completed, exercises: [squat, bench]),
            (date: 5, status: .completed, exercises: [row]),
            (date: 9, status: .planned, exercises: [curl])
        ], in: context)

        #expect(ExercisePicking.recentlyUsed(in: [squat, bench, row, curl]).map(\.name) == ["Row", "Bench", "Squat"])
        #expect(ExercisePicking.recentlyUsed(in: [squat, bench, row, curl], limit: 1).map(\.name) == ["Row"])
    }

    @Test("a logged set on a still-open day counts, dated by its completion")
    func sr_dcc62e13_ak_hcb6_loggedSetCounts() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", in: context)
        let curl = exercise("Curl", in: context)
        let block = block(days: [
            (date: 1, status: .completed, exercises: [squat]),
            (date: 2, status: .planned, exercises: [curl])
        ], in: context)
        let slot = try #require(block.allDays.last?.sortedExercises.first)
        // A performed set: a loaded exercise's set with weight 0 counts as skipped.
        let set = LoggedSet()
        set.weight = 20
        set.reps = 10
        set.completedAt = Self.date(3)
        set.exercise = slot
        slot.loggedSets.append(set)
        context.insert(set)

        #expect(ExercisePicking.recentlyUsed(in: [squat, curl]).map(\.name) == ["Curl", "Squat"])
    }

    @Test("a substituted slot counts for the substitute, not the planned exercise")
    func sr_dcc62e13_ak_yy0b_substitutionCountsForSubstitute() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", in: context)
        let beltSquat = exercise("Belt Squat", in: context)
        let block = block(days: [(date: 1, status: .completed, exercises: [squat])], in: context)
        let slot = try #require(block.allDays.first?.sortedExercises.first)
        slot.loggedExercise = beltSquat

        #expect(ExercisePicking.recentlyUsed(in: [squat, beltSquat]).map(\.name) == ["Belt Squat"])
    }

    // MARK: - In this block

    @Test("in this block: distinct effective exercises in plan order, library only")
    func sr_dcc62e13_ak_ykxy_inBlock() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", in: context)
        let bench = exercise("Bench", in: context)
        let hidden = exercise("Hidden", in: context)
        let block = block(days: [
            (date: 1, status: .planned, exercises: [squat, hidden]),
            (date: 2, status: .planned, exercises: [bench, squat])
        ], in: context)

        #expect(ExercisePicking.inBlock(block, among: [squat, bench]).map(\.name) == ["Squat", "Bench"])
        #expect(ExercisePicking.inBlock(nil, among: [squat, bench]).isEmpty)
    }

    // MARK: - Search and chips

    @Test("search and muscle chip combine; nothing set lists everything alphabetically")
    func sr_dcc62e13_ak_jcjn_filtered() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", shares: [.quads: 0.6, .glutes: 0.4], in: context)
        let legPress = exercise("Leg Press", shares: [.quads: 1], in: context)
        let bench = exercise("Bench Press", shares: [.chest: 1], in: context)
        let all = [squat, legPress, bench]

        #expect(ExercisePicking.filtered(all, query: "", group: nil).map(\.name) == ["Bench Press", "Leg Press", "Squat"])
        #expect(ExercisePicking.filtered(all, query: "press", group: nil).map(\.name) == ["Bench Press", "Leg Press"])
        #expect(ExercisePicking.filtered(all, query: "", group: .quads).map(\.name) == ["Leg Press", "Squat"])
        #expect(ExercisePicking.filtered(all, query: "press", group: .quads).map(\.name) == ["Leg Press"])
        #expect(ExercisePicking.filterGroups(for: all) == [.chest, .quads, .glutes])
    }

    @Test("create is offered for a new name, not for an existing one or an empty query")
    func sr_bc022a29_ak_gf00_creatableName() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let squat = exercise("Squat", in: context)
        #expect(ExercisePicking.creatableName(for: "  Belt Squat ", in: [squat]) == "Belt Squat")
        #expect(ExercisePicking.creatableName(for: "squat", in: [squat]) == nil)
        #expect(ExercisePicking.creatableName(for: "   ", in: [squat]) == nil)
    }

    // MARK: - Quick create

    @Test("quick create: weight with 1RM is a main lift, without an accessory, defaults stay nil")
    func sr_bc022a29_ak_ryjm_quickWeight() {
        let mainLift = Exercise()
        QuickExerciseDraft(name: " Belt Squat ", measure: .weight, hasOneRM: true).apply(to: mainLift)
        #expect(mainLift.name == "Belt Squat")
        #expect(mainLift.kind == .mainLift)
        #expect(mainLift.load == .loaded)
        #expect(mainLift.target == .reps)
        #expect(mainLift.loadModeRaw == nil)
        #expect(mainLift.measurementTargetRaw == nil)

        let accessory = Exercise()
        QuickExerciseDraft(name: "Cable Fly", measure: .weight, hasOneRM: false).apply(to: accessory)
        #expect(accessory.kind == .accessory)
        #expect(accessory.load == .loaded)
    }

    @Test("quick create: bodyweight and time ignore the 1RM answer")
    func sr_bc022a29_ak_ryjm_quickBodyweightAndTime() {
        let pullUp = Exercise()
        QuickExerciseDraft(name: "Pull-Up", measure: .bodyweight, hasOneRM: true).apply(to: pullUp)
        #expect(pullUp.kind == .accessory)
        #expect(pullUp.load == .bodyweight)
        #expect(pullUp.target == .reps)

        let plank = Exercise()
        QuickExerciseDraft(name: "Plank", measure: .time).apply(to: plank)
        #expect(plank.kind == .accessory)
        #expect(plank.load == .bodyweight)
        #expect(plank.target == .time)
    }

    @Test("quick create: picked muscles share equally, none stays unassigned")
    func sr_bc022a29_ak_pph6_quickMuscles() {
        let exercise = Exercise()
        QuickExerciseDraft(name: "Belt Squat", muscles: [.quads, .glutes]).apply(to: exercise)
        #expect(exercise.muscleShares == [.quads: 0.5, .glutes: 0.5])

        let bare = Exercise()
        QuickExerciseDraft(name: "Thing").apply(to: bare)
        #expect(bare.muscleShares.isEmpty)
    }
}
