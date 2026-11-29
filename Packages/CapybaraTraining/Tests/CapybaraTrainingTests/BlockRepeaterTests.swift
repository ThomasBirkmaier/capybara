import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #412: "Repeat block" builds a new block from a closed one — from week 1 and the block's
/// rule, or week by week — leaves the earlier block untouched, keeps main lifts on RPE and moves
/// other exercises to the weight last reached.
@Suite("BlockRepeater")
@MainActor
struct BlockRepeaterTests {

    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day)) ?? Date()
    }

    private struct Fixture {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        let squat: Exercise
        let curl: Exercise
        let gone: Exercise
    }

    /// Mon/Wed from 1 June. W1 Monday: squat 3×5 @7, curl 3×10 @8 with 60 kg, and an exercise
    /// that is deleted from the library afterwards.
    private func makeSource(
        weeks: Int, accessory: ProgressionType = .moreWeight, deloadWeeks: [Int] = []
    ) throws -> Fixture {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        var main = ProgressionConfig(); main.rirDelta = -0.5
        var accessoryConfig = ProgressionConfig(); accessoryConfig.weightDeltaAbsolute = 2.5
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Strength", startDate: date(6, 1), weekdays: [2, 4], iterations: weeks,
                mainProgression: .moreWeight, mainConfig: main,
                accessoryProgression: accessory, accessoryConfig: accessoryConfig,
                deload: deloadWeeks.isEmpty ? nil : DeloadPlan(weeks: deloadWeeks)
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift
        squat.profile = profile; context.insert(squat)
        let curl = Exercise(); curl.name = "Curl"; curl.profile = profile
        context.insert(curl)
        let gone = Exercise(); gone.name = "Gone"; gone.profile = profile
        context.insert(gone)

        let firstDay = try #require(block.sortedCycles.first?.sortedDays.first)
        for (index, spec) in [(squat, 5, 7.0, Double?.none), (curl, 10, 8.0, Optional(60.0)),
                              (gone, 10, 8.0, Optional(20.0))].enumerated() {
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
        return Fixture(
            container: container, profile: profile, block: block, squat: squat, curl: curl, gone: gone
        )
    }

    private func planned(_ exercise: Exercise, inWeek week: Int, of block: TrainingBlock) -> PlannedExercise? {
        block.sortedCycles.dropFirst(week - 1).first?.sortedDays.first?.sortedExercises
            .first { $0.exercise?.id == exercise.id }
    }

    private func log(_ weight: Double, _ exercise: Exercise, inWeek week: Int, of fixture: Fixture) throws {
        let slot = try #require(planned(exercise, inWeek: week, of: fixture.block))
        let set = LoggedSet()
        set.setIndex = 0; set.reps = 10; set.weight = weight; set.rpe = 8
        set.completedAt = slot.day?.date
        set.exercise = slot
        fixture.container.mainContext.insert(set)
        try fixture.container.mainContext.save()
    }

    /// The library entry is deleted: the slot keeps only its name.
    private func deleteFromLibrary(_ fixture: Fixture) throws {
        for slot in fixture.block.allDays.flatMap(\.exercises) where slot.exercise?.id == fixture.gone.id {
            slot.exerciseNameSnapshot = "Gone"
            slot.exercise = nil
        }
        try fixture.container.mainContext.save()
    }

    private func spec(_ prefill: BlockRepeater.Prefill, start: Date) -> BlockPlanner.NewBlockSpec {
        BlockPlanner.NewBlockSpec(
            name: prefill.name, startDate: start, weekdays: prefill.weekdays, iterations: prefill.weeks,
            mainProgression: prefill.mainProgression, mainConfig: prefill.mainConfig,
            accessoryProgression: prefill.accessoryProgression, accessoryConfig: prefill.accessoryConfig,
            deload: prefill.deload
        )
    }

    // MARK: - From week 1

    @Test("From week 1: the form is prefilled with the block's rule and deload")
    func sr_3d63886e_ak_gzps_prefillFromWeekOne() throws {
        let fixture = try makeSource(weeks: 4, deloadWeeks: [4])
        BlockPlanner.expandPendingIterations(
            in: fixture.block, context: fixture.container.mainContext, calendar: calendar
        )
        let prefill = BlockRepeater.prefill(for: fixture.block)
        #expect(prefill.mode == .fromWeekOne)
        #expect(prefill.name == "Strength · 2")
        #expect(prefill.weekdays == [2, 4])
        #expect(prefill.weeks == 4)
        #expect(prefill.mainProgression == .moreWeight)
        #expect(prefill.accessoryConfig.weightDeltaAbsolute == 2.5)
        #expect(prefill.deload == DeloadPlan(weeks: [4]))
    }

    @Test("From week 1: main lifts keep their RPE, others start from the last weight reached plus a step")
    func sr_3d63886e_ak_jgv8_repeatFromWeekOne() throws {
        let fixture = try makeSource(weeks: 3, deloadWeeks: [3])
        let context = fixture.container.mainContext
        BlockPlanner.expandPendingIterations(in: fixture.block, context: context, calendar: calendar)
        try log(60, fixture.curl, inWeek: 1, of: fixture)
        try log(65, fixture.curl, inWeek: 2, of: fixture)
        try log(50, fixture.curl, inWeek: 3, of: fixture)   // the deload week doesn't count
        try deleteFromLibrary(fixture)

        let prefill = BlockRepeater.prefill(for: fixture.block)
        let repeated = BlockRepeater.repeatBlock(
            fixture.block, spec: spec(prefill, start: date(7, 6)), profile: fixture.profile,
            context: context, snapshots: [], calendar: calendar
        )

        #expect(repeated.repeatedFromBlockId == fixture.block.id)
        #expect(repeated.startDate == date(7, 6))
        // Issue #574: a repeated block is a draft until the athlete schedules it.
        #expect(BlockLifecycle.isDraft(repeated.lifecycleCandidate))
        let root = try #require(repeated.sortedCycles.first)
        #expect(repeated.sortedCycles.count == 1)
        #expect(root.iterations == 3)
        #expect(root.deloadPlan == DeloadPlan(weeks: [3]))
        #expect(root.sortedDays.first?.date == date(7, 6))

        let squat = try #require(planned(fixture.squat, inWeek: 1, of: repeated))
        #expect(squat.targetRPE == 7)
        #expect(squat.plannedWeightManual == nil)
        // Reached 65 kg in W2, plus the +2.5 kg step.
        #expect(planned(fixture.curl, inWeek: 1, of: repeated)?.plannedWeightManual == 67.5)
        #expect(root.sortedDays.first?.exercises.count == 2)
        #expect(root.days.flatMap(\.exercises).allSatisfy { $0.loggedSets.isEmpty })

        // The weeks then roll out from the new week 1 as for any block.
        BlockPlanner.expandPendingIterations(in: repeated, context: context, calendar: calendar)
        #expect(planned(fixture.curl, inWeek: 2, of: repeated)?.plannedWeightManual == 70)
        #expect(repeated.sortedCycles.map(\.isDeloadWeek) == [false, false, true])

        // The earlier block is untouched.
        #expect(fixture.block.sortedCycles.count == 3)
        #expect(planned(fixture.curl, inWeek: 1, of: fixture.block)?.plannedWeightManual == 60)
        #expect(planned(fixture.curl, inWeek: 2, of: fixture.block)?.loggedSets.count == 1)
    }

    @Test("From week 1: a ride between the strength days keeps its place in the week")
    func sr_3d63886e_ak_trqt_repeatKeepsRideInOrder() throws {
        let fixture = try makeSource(weeks: 2)
        let context = fixture.container.mainContext
        let root = try #require(fixture.block.sortedCycles.first)
        // Strength on Monday 1 and Wednesday 3 June; a ride on the Tuesday between them.
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.rideTemplateId = "threshold-3x8"
        ride.date = date(6, 2)
        ride.sortOrder = root.days.count
        ride.cycle = root
        context.insert(ride)
        try context.save()

        let prefill = BlockRepeater.prefill(for: fixture.block)
        let repeated = BlockRepeater.repeatBlock(
            fixture.block, spec: spec(prefill, start: date(7, 6)), profile: fixture.profile,
            context: context, snapshots: [], calendar: calendar
        )
        let days = try #require(repeated.sortedCycles.first).sortedDays
        #expect(days.map(\.isCycling) == [false, true, false])
        #expect(days.map(\.date) == [date(7, 6), date(7, 7), date(7, 8)])
        #expect(days.map(\.sortOrder) == [0, 1, 2])
    }

    @Test("Nothing logged: the plan is copied as it was")
    func sr_3d63886e_ak_qgnb_repeatWithoutLogs() throws {
        let fixture = try makeSource(weeks: 2)
        let prefill = BlockRepeater.prefill(for: fixture.block)
        let repeated = BlockRepeater.repeatBlock(
            fixture.block, spec: spec(prefill, start: date(7, 6)), profile: fixture.profile,
            context: fixture.container.mainContext, snapshots: [], calendar: calendar
        )
        #expect(planned(fixture.curl, inWeek: 1, of: repeated)?.plannedWeightManual == 60)
    }

    // MARK: - Every week

    @Test("Hand-planned weeks are copied one by one, moved by whole weeks, deload marks kept")
    func sr_3d63886e_ak_rgzn_repeatEveryWeek() throws {
        let fixture = try makeSource(weeks: 1, accessory: .none)
        let context = fixture.container.mainContext
        let block = fixture.block
        _ = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let third = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        third.isDeload = true
        third.name = "Deload"
        try log(70, fixture.curl, inWeek: 2, of: fixture)

        let prefill = BlockRepeater.prefill(for: block)
        #expect(prefill.mode == .everyWeek)
        #expect(prefill.weeks == 3)
        #expect(prefill.deload?.weeks == [3])

        let repeated = BlockRepeater.repeatBlock(
            block, spec: spec(prefill, start: date(6, 29)), profile: fixture.profile,
            context: context, snapshots: [], calendar: calendar
        )
        let cycles = repeated.sortedCycles
        #expect(cycles.map(\.name) == ["W1", "W2", "Deload"])
        #expect(cycles.map(\.isDeloadWeek) == [false, false, true])
        #expect(cycles.map(\.isRoot) == [true, false, false])
        #expect(cycles.allSatisfy { $0.generatedFromCycleId == nil && $0.iterations == 1 })
        // Four weeks later, same weekdays.
        #expect(cycles.map { $0.sortedDays.first?.date } == [date(6, 29), date(7, 6), date(7, 13)])
        #expect(cycles[0].sortedDays.count == 2)
        // Reached 70 kg where 60 were planned: every week moves by +10 kg.
        let curls = (1...3).map { planned(fixture.curl, inWeek: $0, of: repeated)?.plannedWeightManual }
        #expect(curls == [70, 70, 70])
        #expect(planned(fixture.squat, inWeek: 2, of: repeated)?.targetRPE == 7.5)
        #expect(BlockPlanner.pendingIterationCount(in: repeated) == 0)
    }

    @Test("The repeated name counts up")
    func sr_3d63886e_ak_br06_names() {
        #expect(BlockRepeater.nextName(after: "Hypertrophy") == "Hypertrophy · 2")
        #expect(BlockRepeater.nextName(after: "Hypertrophy · 2") == "Hypertrophy · 3")
        #expect(BlockRepeater.nextName(after: "") == "")
    }
}
