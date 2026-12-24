import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #516: a block from the form (weeks, progression, deload) rolls out into real weeks, a
/// deload week follows its rule, "Add week" continues after a deload, and a day's edits can be
/// carried into the coming weeks without touching trained days.
@Suite("Block form weeks")
@MainActor
struct BlockFormWeeksTests {

    private let calendar = Calendar(identifier: .gregorian)
    /// Monday, 2026-06-01.
    private var monday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)) ?? Date()
    }

    private func date(_ day: Int) -> Date? {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day))
    }

    private struct Fixture {
        let container: ModelContainer
        let block: TrainingBlock
        let squat: Exercise
        let curl: Exercise
        let row: Exercise
    }

    /// A 6-week block on Mon/Wed: main lifts +0.5 RPE per week, accessories +2.5 kg per week,
    /// deload in week 4 with the standard rule. W1 Monday: squat 3×5 @7, curl 3×10 @8 with 60 kg.
    private func makeFormBlock(weeks: Int = 6, deloadWeeks: [Int] = [4]) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)

        var main = ProgressionConfig(); main.rirDelta = -0.5
        var accessory = ProgressionConfig(); accessory.weightDeltaAbsolute = 2.5
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Strength", startDate: monday, weekdays: [2, 4], iterations: weeks,
                mainProgression: .moreWeight, mainConfig: main,
                accessoryProgression: .moreWeight, accessoryConfig: accessory,
                deload: deloadWeeks.isEmpty ? nil : DeloadPlan(weeks: deloadWeeks)
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )

        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift
        squat.profile = profile; context.insert(squat)
        let curl = Exercise(); curl.name = "Curl"; curl.profile = profile
        context.insert(curl)
        let row = Exercise(); row.name = "Row"; row.profile = profile
        context.insert(row)

        let firstDay = try #require(block.sortedCycles.first?.sortedDays.first)
        for (index, spec) in [(squat, 5, 7.0, Double?.none), (curl, 10, 8.0, Optional(60.0))].enumerated() {
            let planned = PlannedExercise()
            planned.exercise = spec.0
            planned.plannedSets = 3
            planned.plannedReps = spec.1
            planned.targetRPE = spec.2
            planned.plannedWeightManual = spec.3
            planned.sortOrder = index
            planned.day = firstDay
            firstDay.exercises.append(planned)
            context.insert(planned)
        }
        try context.save()
        return Fixture(container: container, block: block, squat: squat, curl: curl, row: row)
    }

    private func planned(_ exercise: Exercise, inWeek week: Int, of block: TrainingBlock) throws -> PlannedExercise {
        let cycle = try #require(block.sortedCycles.dropFirst(week - 1).first)
        let day = try #require(cycle.sortedDays.first)
        return try #require(day.sortedExercises.first { $0.exercise?.id == exercise.id })
    }

    // MARK: - Form → weeks

    @Test("createBlock stores the form's progression and deload on week 1; a deload past the end does nothing")
    func sr_948a1024_ak_wjds_createBlockStoresRecipe() throws {
        let fixture = try makeFormBlock(weeks: 5, deloadWeeks: [4, 6])
        let root = try #require(fixture.block.sortedCycles.first)
        #expect(root.iterations == 5)
        #expect(root.progressionType == .moreWeight)
        #expect(root.progressionConfig.rirDelta == -0.5)
        #expect(root.accessoryProgressionConfig.weightDeltaAbsolute == 2.5)
        #expect(root.deloadPlan == DeloadPlan(weeks: [4, 6]))
        #expect(root.isDeload == nil)
        BlockPlanner.expandPendingIterations(
            in: fixture.block, context: fixture.container.mainContext, calendar: calendar
        )
        #expect(fixture.block.sortedCycles.map(\.isDeloadWeek) == [false, false, false, true, false])
    }

    @Test("Week 1 needs an exercise before the weeks can be created")
    func sr_fc5bbb90_ak_wccw_templateGate() throws {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); container.mainContext.insert(profile)
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2], iterations: 4),
            profile: profile, context: container.mainContext, snapshots: [], calendar: calendar
        )
        #expect(BlockPlanner.pendingIterationCount(in: block) == 3)
        #expect(!BlockPlanner.pendingWeeksHaveTemplate(in: block))

        let fixture = try makeFormBlock()
        #expect(BlockPlanner.pendingWeeksHaveTemplate(in: fixture.block))
    }

    @Test("Create weeks rolls out every week with progression; the deload week follows its rule")
    func sr_fc5bbb90_ak_s5s7_sr_948a1024_ak_q8bx_createWeeksWithDeload() throws {
        let fixture = try makeFormBlock()
        let block = fixture.block
        let created = BlockPlanner.expandPendingIterations(
            in: block, context: fixture.container.mainContext, calendar: calendar
        )
        #expect(created == 5)

        let cycles = block.sortedCycles
        #expect(cycles.map(\.name) == ["W1", "W2", "W3", "W4", "W5", "W6"])
        #expect(cycles.map(\.isDeloadWeek) == [false, false, false, true, false, false])
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
        // Week 4 starts on Monday 22 June, a deload week is still a week on the calendar.
        #expect(cycles[3].sortedDays.first?.date == date(22))

        let squat = try (1...6).map { try planned(fixture.squat, inWeek: $0, of: block) }
        #expect(squat.map(\.targetRPE) == [7, 7.5, 8, 6, 8.5, 9])
        #expect(squat.map(\.plannedSets) == [3, 3, 3, 2, 3, 3])

        let curl = try (1...6).map { try planned(fixture.curl, inWeek: $0, of: block) }
        #expect(curl.map(\.plannedWeightManual) == [60, 62.5, 65, 65, 67.5, 70])
        #expect(curl.map(\.targetRPE) == [8, 8, 8, 6, 8, 8])
        #expect(curl.map(\.plannedSets) == [3, 3, 3, 2, 3, 3])
    }

    @Test("Deload rule: fewer sets (at least one), lighter weights on a 0.5 kg grid, lower RPE")
    func sr_948a1024_ak_y7yj_sr_948a1024_ak_yydh_deloadRule() {
        let rule = DeloadRule(setsPercent: 40, weightPercent: 10, rpeDrop: 2)
        #expect(rule.sets(from: 5) == 3)
        #expect(rule.sets(from: 3) == 2)
        #expect(rule.sets(from: 1) == 1)
        #expect(rule.sets(from: 0) == 0)
        #expect(rule.weight(from: 62.5) == 56.5)
        #expect(rule.weight(from: 0) == 0)
        #expect(rule.rpe(from: 8) == 6)
        #expect(rule.rpe(from: 7) == RPETable.minRPE)
        #expect(rule.rpe(from: 0) == 0)

        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 4, plannedReps: 5, targetRPE: 9, plannedWeightManual: nil, isMainLift: true,
            setPlans: [SetPlan(reps: 3, rpe: 9.5), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8),
                       SetPlan(reps: 5, rpe: 8)]
        )
        let light = ProgressionGenerator.deloaded(base, rule: .standard)
        #expect(light.plannedSets == 2)
        #expect(light.setPlans == [SetPlan(reps: 3, rpe: 7.5), SetPlan(reps: 5, rpe: 6)])
        #expect(light.targetRPE == 7)
    }

    @Test("A deload week doesn't advance the progression")
    func sr_948a1024_ak_q8bx_progressionSteps() {
        let deload = DeloadPlan(weeks: [4])
        let steps = (0..<6).map { BlockWeeks.progressionSteps(iteration: $0, deload: deload) }
        #expect(steps == [0, 1, 2, 2, 3, 4])
        #expect((0..<3).map { BlockWeeks.progressionSteps(iteration: $0, deload: nil) } == [0, 1, 2])
        #expect(DeloadPlan(weeks: [1, 3, 3, 2]).weeks == [2, 3])
    }

    @Test("Add week after a deload continues from the last ordinary week, dated after the deload")
    func sr_bafdec6c_ak_pqpf_addWeekAfterDeload() throws {
        let fixture = try makeFormBlock(weeks: 4, deloadWeeks: [4])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)

        let added = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(added.name == "W5")
        #expect(!added.isDeloadWeek)
        #expect(added.sortedDays.first?.date == date(29))
        // W3 is RPE 8 / 65 kg; W5 is one step on from it, not from the deload.
        #expect(try planned(fixture.squat, inWeek: 5, of: block).targetRPE == 8.5)
        #expect(try planned(fixture.squat, inWeek: 5, of: block).plannedSets == 3)
        #expect(try planned(fixture.curl, inWeek: 5, of: block).plannedWeightManual == 67.5)
    }

    // MARK: - Carry a change into the coming weeks

    @Test("The change log folds edits of an exercise added in the same session into its add")
    func sr_b4bb205b_ak_t4nh_changeLogFolds() {
        let added = UUID(), original = UUID(), curl = UUID(), row = UUID(), squat = UUID()
        var log = PlanChangeLog()
        log.record(.addExercise(plannedID: added, exerciseID: curl))
        log.record(.addSet(exerciseID: curl), on: added)
        log.record(.replaceExercise(from: curl, to: row), on: added)
        log.record(.step(exerciseID: row, field: .rpe, index: 0, delta: 1), on: added)
        log.record(.step(exerciseID: squat, field: .reps, index: 1, delta: -1), on: UUID())
        // The same catalog exercise was already on the day: its own edit is kept.
        log.record(.addSet(exerciseID: row), on: original)
        #expect(log.changes == [
            .addExercise(plannedID: added, exerciseID: row),
            .step(exerciseID: squat, field: .reps, index: 1, delta: -1),
            .addSet(exerciseID: row)
        ])
        log.record(.removeExercise(exerciseID: row), on: added)
        #expect(log.changes == [
            .step(exerciseID: squat, field: .reps, index: 1, delta: -1),
            .addSet(exerciseID: row)
        ])
        log.clear()
        #expect(log.isEmpty)
    }

    @Test("Add week after a week named \"Deload\" gets a week number, not the deload's name")
    func sr_bafdec6c_ak_pqpf_addWeekAfterNamedDeload() throws {
        let fixture = try makeFormBlock(weeks: 3, deloadWeeks: [3])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        let deload = try #require(block.sortedCycles.last)
        deload.name = "Deload"

        let added = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(added.name == "W4")
        #expect(!added.isDeloadWeek)
    }

    @Test("A week 1 with only a ride can be rolled out")
    func sr_fc5bbb90_ak_hkd9_rideOnlyTemplate() throws {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); container.mainContext.insert(profile)
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Bike", startDate: monday, weekdays: [2], iterations: 3),
            profile: profile, context: container.mainContext, snapshots: [], calendar: calendar
        )
        let day = try #require(block.sortedCycles.first?.sortedDays.first)
        day.sessionType = .cycling
        #expect(BlockPlanner.pendingWeeksHaveTemplate(in: block))
    }

    @Test("Changes replay on the same day of untrained later weeks, keeping their progression")
    func sr_b4bb205b_ak_y6t7_propagateSkipsTrainedDays() throws {
        let fixture = try makeFormBlock(weeks: 4, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)

        // W3 Monday was trained: one completed set.
        let trained = try planned(fixture.squat, inWeek: 3, of: block)
        let set = LoggedSet()
        set.setIndex = 0; set.reps = 5; set.weight = 100; set.rpe = 8
        set.completedAt = trained.day?.date
        set.exercise = trained
        context.insert(set)
        try context.save()

        let source = try #require(block.sortedCycles.first?.sortedDays.first)
        let targets = PlanPropagation.targetDays(after: source)
        #expect(targets.map { $0.cycle?.name } == ["W2", "W4"])

        // On W1 Monday: one more squat set, squat RPE +0.5 on the first row, curl → row.
        var log = PlanChangeLog()
        log.record(.addSet(exerciseID: fixture.squat.id))
        log.record(.step(exerciseID: fixture.squat.id, field: .rpe, index: 0, delta: 1))
        log.record(.stepAll(exerciseID: fixture.squat.id, field: .reps, delta: 1))
        log.record(.replaceExercise(from: fixture.curl.id, to: fixture.row.id))
        let changed = PlanPropagation.apply(
            log, from: source, context: context,
            using: PlanPropagation.Context(
                exercise: { id in [fixture.row, fixture.curl, fixture.squat].first { $0.id == id } },
                weightStep: { _ in 2.5 }
            )
        )
        #expect(changed == 2)

        let weekTwo = try planned(fixture.squat, inWeek: 2, of: block)
        #expect(weekTwo.resolvedSetPlans.map(\.rpe) == [8, 7.5, 7.5, 7.5])
        let weekFour = try planned(fixture.squat, inWeek: 4, of: block)
        #expect(weekFour.resolvedSetPlans.map(\.rpe) == [9, 8.5, 8.5, 8.5])
        #expect(weekFour.resolvedSetPlans.map(\.reps) == [6, 6, 6, 6])
        #expect(try planned(fixture.row, inWeek: 2, of: block).plannedWeightManual == 62.5)

        // The trained week and the other weekday stay as they were.
        #expect(trained.plannedSets == 3)
        #expect(try planned(fixture.curl, inWeek: 3, of: block).plannedWeightManual == 65)
        let wednesday = try #require(block.sortedCycles[1].sortedDays.dropFirst().first)
        #expect(wednesday.exercises.isEmpty)
    }

    @Test("A week marked as deload is read from the flag, not guessed")
    func sr_948a1024_ak_vp0k_weekFlagWins() throws {
        let fixture = try makeFormBlock(weeks: 3, deloadWeeks: [3])
        BlockPlanner.expandPendingIterations(
            in: fixture.block, context: fixture.container.mainContext, calendar: calendar
        )
        let cycles = fixture.block.sortedCycles
        #expect(cycles[2].isDeload == true)
        #expect(cycles[1].isDeload == nil)
    }
}

extension BlockFormWeeksTests {
    @Test("Deleting a created week makes the block a week shorter instead of offering it again")
    func sr_650d6f41_ak_pt09_deleteCreatedWeek() throws {
        let fixture = try makeFormBlock(weeks: 4, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        let weekThree = try #require(block.sortedCycles.dropFirst(2).first)

        BlockPlanner.deleteCycle(weekThree, from: block, context: context)
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W4"])
        #expect(block.sortedCycles.first?.iterations == 3)
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
    }
}

// Blind spot a mutation run found (`scripts/mutation-testing`): no test added an exercise.
extension BlockFormWeeksTests {
    @Test("An exercise added to a day arrives in the later weeks with its plan, set by set")
    func sr_b4bb205b_ak_jpx8_propagateAddedExercise() throws {
        let fixture = try makeFormBlock(weeks: 3, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        let source = try #require(block.sortedCycles.first?.sortedDays.first)

        let added = PlannedExercise()
        added.exercise = fixture.row
        added.plannedSets = 2
        added.plannedReps = 8
        added.targetRPE = 7
        added.sortOrder = 2
        added.day = source
        source.exercises.append(added)
        context.insert(added)
        added.setPlanOverrides = [SetPlan(reps: 8, rpe: 7, weight: 50), SetPlan(reps: 6, rpe: 9, weight: 55)]
        try context.save()
        let overrides = added.setPlanOverrides
        try #require(overrides.count == 2)

        var log = PlanChangeLog()
        log.record(.addExercise(plannedID: added.id, exerciseID: fixture.row.id))
        let changed = PlanPropagation.apply(
            log, from: source, context: context,
            using: PlanPropagation.Context(exercise: { _ in nil }, weightStep: { _ in 2.5 })
        )
        #expect(changed == 2)

        for week in [2, 3] {
            let copy = try planned(fixture.row, inWeek: week, of: block)
            #expect(copy.id != added.id)
            #expect(copy.plannedSets == 2)
            #expect(copy.plannedReps == 8)
            #expect(copy.targetRPE == 7)
            #expect(copy.setPlanOverrides == overrides)
        }
        // Applying it again adds nothing: the exercise is already there.
        #expect(PlanPropagation.apply(
            log, from: source, context: context,
            using: PlanPropagation.Context(exercise: { _ in nil }, weightStep: { _ in 2.5 })
        ) == 0)
    }
}

// MARK: - Issue #1125: the same session in another week, moved and added sessions

extension BlockFormWeeksTests {

    private func days(of block: TrainingBlock, week: Int) -> [TrainingDay] {
        block.sortedCycles.dropFirst(week - 1).first?.sortedDays ?? []
    }

    @Test("A change goes to the session in the same place, else on the same weekday; a ride doesn't shift it")
    func sr_b4bb205b_ak_ws54_sameSessionInLaterWeeks() throws {
        let fixture = try makeFormBlock(weeks: 3, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        let source = try #require(days(of: block, week: 1).first)
        let weekTwoMonday = try #require(days(of: block, week: 2).first)
        let weekThreeMonday = try #require(days(of: block, week: 3).first)

        // A ride before Monday's session in week 2.
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.date = try #require(date(8))
        ride.sortOrder = -1
        context.insert(ride)
        ride.cycle = weekTwoMonday.cycle
        weekTwoMonday.cycle?.days.append(ride)
        // Week 3's Monday session moved to Tuesday: no Monday, the same place.
        weekThreeMonday.date = try #require(date(16))
        try context.save()
        #expect(PlanPropagation.targetDays(after: source).map(\.id) == [weekTwoMonday.id, weekThreeMonday.id])

        // Week 2's two sessions swapped: Monday's session is the first one, now on Wednesday.
        let weekTwoWednesday = try #require(days(of: block, week: 2).last)
        weekTwoMonday.date = try #require(date(10))
        weekTwoWednesday.date = try #require(date(8))
        #expect(PlanPropagation.targetDays(after: source).first?.id == weekTwoMonday.id)

        // Deleted: week 3 holds one strength session less, so none there is the same.
        context.delete(weekThreeMonday)
        try context.save()
        #expect(PlanPropagation.targetDays(after: source).map(\.id) == [weekTwoMonday.id])
    }

    @Test("A change to the back-off sets reaches the back-off sets of later weeks, not the top set")
    func sr_b4bb205b_ak_typj_secondSlotOfAnExercise() throws {
        let fixture = try makeFormBlock(weeks: 2, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        let monday = try #require(days(of: block, week: 1).first)
        let backOff = PlannedExercise()
        backOff.exercise = fixture.squat
        backOff.plannedSets = 3
        backOff.plannedReps = 8
        backOff.targetRPE = 7
        backOff.sortOrder = 2
        backOff.day = monday
        monday.exercises.append(backOff)
        context.insert(backOff)
        try context.save()
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        #expect(backOff.occurrence == 1)

        let helpers = PlanPropagation.Context(
            exercise: { id in [fixture.row, fixture.curl, fixture.squat].first { $0.id == id } },
            weightStep: { _ in 2.5 }
        )
        func squats() throws -> [PlannedExercise] {
            try #require(days(of: block, week: 2).first).sortedExercises.filter { $0.exercise?.id == fixture.squat.id }
        }
        var log = PlanChangeLog()
        log.record(.step(exerciseID: fixture.squat.id, field: .reps, index: 0, delta: 1), on: backOff.id, occurrence: 1)
        #expect(PlanPropagation.apply(log, from: monday, context: context, using: helpers) == 1)
        #expect(try squats().map { $0.resolvedSetPlans.map(\.reps) } == [[5, 5, 5], [9, 8, 8]])

        var removal = PlanChangeLog()
        removal.record(.removeExercise(exerciseID: fixture.squat.id), on: backOff.id, occurrence: 1)
        PlanPropagation.apply(removal, from: monday, context: context, using: helpers)
        try context.save()
        #expect(try squats().map { $0.resolvedSetPlans.map(\.reps) } == [[5, 5, 5]])
    }

    @Test("Week 1's last session trained a week late doesn't move or stretch the weeks created after it")
    func sr_fc5bbb90_ak_v1cn_weeksFromThePlannedDays() throws {
        let fixture = try makeFormBlock(weeks: 4, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        let wednesday = try #require(days(of: block, week: 1).last)
        wednesday.date = try #require(date(8))
        try context.save()

        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)

        #expect(block.sortedCycles.count == 4)
        #expect(days(of: block, week: 2).map(\.date) == [date(8), date(10)].compactMap { $0 })
        #expect(days(of: block, week: 4).map(\.date) == [date(22), date(24)].compactMap { $0 })
    }

    @Test("An added week starts after where the latest week's sessions were planned")
    func sr_bafdec6c_ak_tygx_addWeekAfterThePlannedDays() throws {
        let fixture = try makeFormBlock(weeks: 2, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        let wednesday = try #require(days(of: block, week: 2).last)
        wednesday.date = try #require(date(15))
        try context.save()

        let added = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(added.sortedDays.map(\.date) == [date(15), date(17)].compactMap { $0 })
    }

    @Test("An added week leaves out an exercise added in the gym without planned sets and keeps notes")
    func sr_bafdec6c_ak_vpzv_addWeekCopiesThePlan() throws {
        let fixture = try makeFormBlock(weeks: 2, deloadWeeks: [])
        let block = fixture.block
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        let monday = try #require(days(of: block, week: 2).first)
        let extra = PlannedExercise()
        extra.exercise = fixture.row
        extra.plannedSets = 0
        extra.sortOrder = 5
        extra.day = monday
        monday.exercises.append(extra)
        context.insert(extra)
        try planned(fixture.curl, inWeek: 2, of: block).note = "Slow"
        try context.save()

        let added = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let addedMonday = try #require(added.sortedDays.first)
        #expect(!addedMonday.exercises.contains { $0.exercise?.id == fixture.row.id })
        #expect(addedMonday.exercises.first { $0.exercise?.id == fixture.curl.id }?.note == "Slow")
    }
}
