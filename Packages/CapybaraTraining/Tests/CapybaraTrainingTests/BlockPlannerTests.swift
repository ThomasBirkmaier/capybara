import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The block-builder logic: block creation with default training days, appending a
/// progressed iteration, idempotent materialization, and day scheduling.
@Suite("BlockPlanner")
@MainActor
struct BlockPlannerTests {

    private let calendar = Calendar(identifier: .gregorian)
    /// Monday, 2026-06-01.
    private var monday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)) ?? Date()
    }

    private func weekday(_ date: Date) -> Int { calendar.component(.weekday, from: date) }

    private func makeStore() throws -> (ModelContainer, AthleteProfile) {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile(); profile.name = "Lifter"
        container.mainContext.insert(profile)
        return (container, profile)
    }

    // MARK: - Block creation

    @Test("The block form suggests the next free \"Block n\" as the new block's name")
    func sr_06b84e3e_ak_k9f5_suggestedName() {
        #expect(BlockPlanner.suggestedName(existing: []) == "Block 1")
        #expect(BlockPlanner.suggestedName(existing: ["Block 1", "Block 3"]) == "Block 4")
        #expect(BlockPlanner.suggestedName(existing: ["Hypertrophy", "Strength"]) == "Block 3")
        #expect(BlockPlanner.suggestedName(existing: ["Hypertrophy", " block 2 "]) == "Block 3")
    }

    @Test("createBlock seeds W1 with one empty day per default weekday")
    func sr_06b84e3e_ak_bg0h_createBlockDefaultDays() throws {
        let (container, profile) = try makeStore()
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4, 6], iterations: 4
            ),
            profile: profile, context: container.mainContext, snapshots: [], calendar: calendar
        )

        #expect(block.cycles.count == 1)
        let cycle = try #require(block.sortedCycles.first)
        #expect(cycle.name == "W1")
        #expect(cycle.iterations == 4)
        #expect(cycle.progressionType == ProgressionType.none)

        let days = cycle.sortedDays
        #expect(days.count == 3)
        #expect(days.map { weekday($0.date) } == [2, 4, 6])
        #expect(days.allSatisfy { $0.exercises.isEmpty && $0.iterationIndex == 0 })
    }

    @Test("createBlock creates a draft that never starts by itself; scheduled, it runs from its first day (#574)")
    func sr_597e237f_ak_gy49_createBlockStartsAsDraft() throws {
        let (container, profile) = try makeStore()
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4, 6], iterations: 4
            ),
            profile: profile, context: container.mainContext, snapshots: [], calendar: calendar
        )

        #expect(!block.isPlanningFinished)
        let dayBefore = monday.addingTimeInterval(-86_400)
        let weekLater = monday.addingTimeInterval(7 * 86_400)
        #expect(BlockLifecycle.isDraft(block.lifecycleCandidate))
        #expect(!BlockLifecycle.isActive(block.lifecycleCandidate, today: weekLater, calendar: calendar))

        block.schedule()
        #expect(BlockLifecycle.isScheduled(block.lifecycleCandidate, today: dayBefore, calendar: calendar))
        #expect(!BlockLifecycle.isActive(block.lifecycleCandidate, today: dayBefore, calendar: calendar))
        #expect(BlockLifecycle.isActive(block.lifecycleCandidate, today: monday, calendar: calendar))
    }

    @Test("createBlock appends a strictly higher sortOrder after deleting a non-last block")
    func sr_06b84e3e_ak_tshg_createBlockSortOrderAfterDeletingMiddleBlock() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block0 = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B0", startDate: monday, weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let block1 = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B1", startDate: monday, weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let block2 = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B2", startDate: monday, weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        #expect([block0, block1, block2].map(\.sortOrder) == [0, 1, 2])

        // Delete the middle block — a count-based sortOrder would let the next created
        // block collide with a survivor's sortOrder.
        context.delete(block1)
        context.saveChanges()

        let block3 = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B3", startDate: monday, weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )

        let survivors = [block0, block2, block3]
        #expect(Set(survivors.map(\.sortOrder)).count == survivors.count)
        #expect(block3.sortOrder == 3)
    }

    @Test("createBlock without weekdays starts empty")
    func sr_06b84e3e_ak_dg6q_createBlockNoWeekdays() throws {
        let (container, profile) = try makeStore()
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Free", startDate: monday, weekdays: [], iterations: 1
            ),
            profile: profile, context: container.mainContext, snapshots: [], calendar: calendar
        )
        #expect(block.sortedCycles.first?.days.isEmpty == true)
    }

    // MARK: - Fixture with exercises

    /// W1 with Mon/Wed days, a main lift (3×5 @8), a variation (base × 0.9) and an accessory
    /// (3×10, 60 kg manual).
    private func makePlannedBlock(
        iterations: Int, type: ProgressionType, config: ProgressionConfig,
        in context: ModelContext, profile: AthleteProfile
    ) throws -> TrainingBlock {
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Block", startDate: monday, weekdays: [2, 4], iterations: iterations
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let cycle = try #require(block.sortedCycles.first)
        cycle.progressionType = type
        cycle.progressionConfig = config

        let squat = Exercise(); squat.name = "Low-Bar Squat"; squat.kind = .mainLift
        squat.profile = profile; context.insert(squat)
        let highBar = Exercise(); highBar.name = "High-Bar Squat"
        highBar.oneRMBaseExerciseId = squat.id; highBar.oneRMFactor = 0.9
        highBar.profile = profile; context.insert(highBar)
        let curl = Exercise(); curl.name = "Curl"; curl.profile = profile
        context.insert(curl)

        let firstDay = try #require(cycle.sortedDays.first)
        for (index, spec) in [(squat, 5, 8.0, nil), (highBar, 5, 8.0, nil),
                              (curl, 10, 8.0, Optional(60.0))].enumerated() {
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
        return block
    }

    // MARK: - Add iteration

    @Test("addCycle appends a progressed copy scheduled on the default weekdays")
    func sr_bafdec6c_ak_hndh_addCycleProgresses() throws {
        let (container, profile) = try makeStore()
        var config = ProgressionConfig(); config.repsDelta = 2
        let block = try makePlannedBlock(
            iterations: 1, type: .moreReps, config: config,
            in: container.mainContext, profile: profile
        )

        let second = try #require(BlockPlanner.addCycle(
            to: block, context: container.mainContext, calendar: calendar
        ))
        #expect(second.name == "W2")
        #expect(second.generatedFromCycleId == nil)

        let days = second.sortedDays
        #expect(days.count == 2)
        // Continue on the default weekdays after Wed 3rd → Mon 8th, Wed 10th.
        #expect(days.map { weekday($0.date) } == [2, 4])
        #expect(days[0].date == calendar.date(from: DateComponents(year: 2026, month: 6, day: 8)))

        // +2 reps on every copied exercise; the empty second day copied empty.
        let copied = days[0].sortedExercises
        #expect(copied.map(\.plannedReps) == [7, 7, 12])
        #expect(copied.map(\.plannedSets) == [3, 3, 3])
    }

    // MARK: - Materialize

    @Test("materialize expands iterations with progression and is idempotent")
    func sr_fc5bbb90_ak_s5s7_materializeIdempotent() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        var config = ProgressionConfig(); config.setsDelta = 1
        let block = try makePlannedBlock(
            iterations: 3, type: .moreSets, config: config, in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        #expect(block.cycles.count == 3)
        let generated = block.sortedCycles.dropFirst()
        #expect(generated.map(\.name) == ["W2", "W3"])
        #expect(generated.allSatisfy { $0.generatedFromCycleId == template.id })
        // Iteration 1: 3+1 sets, iteration 2: 3+2 — and dates shift by whole weeks.
        #expect(generated.map { $0.sortedDays[0].sortedExercises[0].plannedSets } == [4, 5])
        #expect(generated.map { $0.sortedDays[0].date }
            == [7, 14].map { calendar.date(byAdding: .day, value: $0, to: monday) })

        // Edit the template, re-run: generated siblings are replaced, not duplicated.
        template.sortedDays[0].sortedExercises[0].plannedReps = 6
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        #expect(block.cycles.count == 3)
        let regenerated = block.sortedCycles.dropFirst()
        #expect(regenerated.map { $0.sortedDays[0].sortedExercises[0].plannedReps } == [6, 6])
    }

    @Test("materialize keeps the generated cycle's dates disjoint from the base cycle at an exact 7-day span")
    func sr_fc5bbb90_ak_pzfd_materializeExactWeekSpanStaysDisjoint() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Block", startDate: monday, weekdays: [2], iterations: 2),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let template = try #require(block.sortedCycles.first)

        // Force an exact 7-day base span (Mon + the following Mon) — the boundary case where
        // ceil(7/7) used to under-shift the next iteration onto the base cycle's own last day,
        // so two cycles' sessions landed on the same calendar day (issue #315).
        for day in template.days { context.delete(day) }
        template.days.removeAll()
        let secondMonday = try #require(calendar.date(byAdding: .day, value: 7, to: monday))
        for (index, date) in [monday, secondMonday].enumerated() {
            let day = TrainingDay()
            day.date = date
            day.sortOrder = index
            day.iterationIndex = 0
            day.cycle = template
            template.days.append(day)
            context.insert(day)
        }
        try context.save()

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)

        let baseDates = Set(template.sortedDays.map(\.date))
        let generated = try #require(block.sortedCycles.dropFirst().first)
        let generatedDates = Set(generated.sortedDays.map(\.date))
        #expect(baseDates.isDisjoint(with: generatedDates))
    }

    @Test("materialize takes the RIR path for variations, kg path for accessories")
    func sr_ee22e293_ak_jjr8_materializeVariationRIRPath() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        var config = ProgressionConfig(); config.rirDelta = -0.5; config.weightDeltaAbsolute = 2.5
        let block = try makePlannedBlock(
            iterations: 2, type: .moreWeight, config: config, in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let copied = try #require(block.sortedCycles.last).sortedDays[0].sortedExercises
        // Main lift AND variation: RPE 8 → 8.5; accessory: 60 kg → 62.5, RPE untouched.
        #expect(copied[0].targetRPE == 8.5)
        #expect(copied[1].targetRPE == 8.5)
        #expect(copied[1].plannedWeightManual == nil)
        #expect(copied[2].targetRPE == 8.0)
        #expect(copied[2].plannedWeightManual == 62.5)
    }

    @Test("materialize decides load-progression from the planned exercise, not a gym substitute")
    func sr_ee22e293_ak_pnst_materializeUsesPlannedExerciseForLoadPath() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        var config = ProgressionConfig()
        config.rirDelta = -0.5
        config.weightDeltaAbsolute = 2.5
        let block = try makePlannedBlock(
            iterations: 2, type: .moreWeight, config: config, in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)

        // The loaded accessory (Curl, 60 kg) was substituted in the gym with a bodyweight
        // movement and logged, so the template day now carries the substitution.
        let bodyweight = Exercise()
        bodyweight.name = "Bodyweight Curl"
        bodyweight.load = .bodyweight
        bodyweight.profile = profile
        context.insert(bodyweight)
        let accessory = template.sortedDays[0].sortedExercises[2]
        accessory.loggedExercise = bodyweight

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let copied = try #require(block.sortedCycles.last).sortedDays[0].sortedExercises
        // The copy plans the ORIGINAL loaded Curl, so the +2.5 kg bump must still apply —
        // the substitute's bodyweight load must not suppress load progression.
        #expect(copied[2].exercise?.name == "Curl")
        #expect(copied[2].loggedExercise == nil)
        #expect(copied[2].plannedWeightManual == 62.5)
    }

    @Test("Split progression: RPE path on main lifts, rep progression on accessories")
    func sr_ee22e293_ak_c4gf_splitProgressionPerExerciseClass() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        var mainConfig = ProgressionConfig(); mainConfig.rirDelta = -0.5
        let block = try makePlannedBlock(
            iterations: 3, type: .moreWeight, config: mainConfig, in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        template.accessoryProgressionType = .moreReps
        var accessoryConfig = ProgressionConfig(); accessoryConfig.repsDelta = 1
        template.accessoryProgressionConfig = accessoryConfig

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let copied = try #require(block.sortedCycles.last).sortedDays[0].sortedExercises
        // Iteration 2 — main lift and variation: RPE 8 → 9, reps untouched.
        #expect(copied[0].targetRPE == 9)
        #expect(copied[0].plannedReps == 5)
        #expect(copied[1].targetRPE == 9)
        // Accessory: +1 rep per iteration, RPE and weight untouched.
        #expect(copied[2].plannedReps == 12)
        #expect(copied[2].targetRPE == 8.0)
        #expect(copied[2].plannedWeightManual == 60)

        // The split survives onto appended iterations ("Neue Iteration").
        let appended = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(appended.accessoryProgressionType == .moreReps)
        #expect(appended.accessoryProgressionConfig.repsDelta == 1)
    }

    @Test("Without an accessory pin, accessories follow the main progression (legacy)")
    func sr_ee22e293_ak_xkkw_accessoryFallbackToMainProgression() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        var config = ProgressionConfig(); config.repsDelta = 2
        let block = try makePlannedBlock(
            iterations: 2, type: .moreReps, config: config, in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        #expect(template.accessoryProgressionRawValue == nil)

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let copied = try #require(block.sortedCycles.last).sortedDays[0].sortedExercises
        // Main lift AND accessory both get +2 reps — the pre-split behavior.
        #expect(copied.map(\.plannedReps) == [7, 7, 12])
    }

    @Test("canMaterialize gates on iterations, template days and generated cycles")
    func sr_fc5bbb90_ak_wccw_canMaterializeGates() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 2, type: .none, config: ProgressionConfig(),
            in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        #expect(BlockPlanner.canMaterialize(template))

        template.iterations = 1
        #expect(!BlockPlanner.canMaterialize(template))
        template.iterations = 2

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let generated = try #require(block.sortedCycles.last)
        #expect(!BlockPlanner.canMaterialize(generated))
    }

    @Test("After a week added by hand nothing waits to be created; week 1's count isn't rolled out behind it")
    func sr_fc5bbb90_ak_v92z_handAddedWeekEndsThePattern() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 3, type: .none, config: ProgressionConfig(),
            in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        #expect(BlockPlanner.pendingIterationCount(in: block) == 2)
        // A week added by hand after week 1 is one week, and the last week planned by hand.
        let trailing = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(trailing.iterations == 1)
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
        let created = BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)
        #expect(created == 0)
        #expect(block.sortedCycles.map(\.id) == [template.id, trailing.id])
        #expect(block.sortedCycles.map(\.sortOrder) == [0, 1])
    }

    @Test("re-materialize keeps sortOrder contiguous so a later addCycle lands last")
    func sr_fc5bbb90_ak_hs74_materializeTwiceKeepsSortOrderContiguous() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 3, type: .none, config: ProgressionConfig(),
            in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)

        let trailing = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(trailing.name == "W2")

        // The documented idempotent re-run: materializing twice must not re-shift the
        // already-shifted trailing cycle out of contiguous sortOrder.
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)

        #expect(block.cycles.count == 4)
        #expect(block.sortedCycles.map(\.sortOrder) == [0, 1, 2, 3])
        #expect(block.sortedCycles.last?.id == trailing.id)

        let appended = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(block.sortedCycles.last?.id == appended.id)
        #expect(appended.sortOrder == block.cycles.count - 1)
    }

    // MARK: - Re-materialize keeps training (#500)

    /// Completes one set on the first exercise of `day`, as the training screen would.
    private func completeSet(on day: TrainingDay, context: ModelContext) throws -> LoggedSet {
        let slot = try #require(day.sortedExercises.first)
        let set = LoggedSet()
        set.setIndex = 0
        set.reps = 5
        set.weight = 100
        set.rpe = 8
        set.completedAt = day.date
        set.exercise = slot
        context.insert(set)
        try context.save()
        return set
    }

    @Test("re-materialize keeps a trained generated week with its sets and regenerates the rest")
    func sr_fc5bbb90_ak_hs74_rematerializeKeepsTrainedWeek() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        var config = ProgressionConfig(); config.setsDelta = 1
        let block = try makePlannedBlock(
            iterations: 4, type: .moreSets, config: config, in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let w2 = try #require(block.sortedCycles.first { $0.name == "W2" })
        let w3Before = try #require(block.sortedCycles.first { $0.name == "W3" })
        let w3ID = w3Before.id
        let loggedDay = try #require(w2.sortedDays.first)
        let set = try completeSet(on: loggedDay, context: context)
        let setID = set.id

        // The reopen-planning path: edit the template and roll the weeks out again.
        template.sortedDays[0].sortedExercises[0].plannedReps = 6
        #expect(BlockPlanner.keptOnRematerialize(template, in: block) == 1)
        let result = BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)

        #expect(result == BlockPlanner.MaterializeResult(keptCount: 1, createdCount: 2))
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "W4"])
        #expect(block.sortedCycles.map(\.sortOrder) == [0, 1, 2, 3])
        // W2 is the very same cycle with its logged set; its plan wasn't touched.
        #expect(block.sortedCycles[1].id == w2.id)
        let keptSets = block.sortedCycles[1].sortedDays[0].sortedExercises[0].sortedLoggedSets
        #expect(keptSets.map(\.id) == [setID])
        #expect(block.sortedCycles[1].sortedDays[0].sortedExercises[0].plannedReps == 5)
        // W3/W4 are regenerated from the edited template, still with their own iteration's
        // progression and dates.
        let regenerated = Array(block.sortedCycles.suffix(2))
        #expect(!regenerated.contains { $0.id == w3ID })
        #expect(regenerated.map { $0.sortedDays[0].sortedExercises[0].plannedReps } == [6, 6])
        #expect(regenerated.map { $0.sortedDays[0].sortedExercises[0].plannedSets } == [5, 6])
        #expect(regenerated.map { $0.sortedDays[0].date }
            == [14, 21].map { calendar.date(byAdding: .day, value: $0, to: monday) })
        #expect(regenerated.allSatisfy { $0.generatedFromCycleId == template.id })
    }

    @Test("re-materialize keeps an untrained week that lies before a trained one")
    func sr_fc5bbb90_ak_hs74_rematerializeKeepsPrefixUpToLastTrainedWeek() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 4, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let ids = block.sortedCycles.map(\.id)
        // W3 skipped (a status, no sets): W2 in front of it must not be regenerated either.
        let w3 = block.sortedCycles[2]
        let skippedDay = try #require(w3.sortedDays.first)
        skippedDay.status = .skipped

        let result = BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)

        #expect(result == BlockPlanner.MaterializeResult(keptCount: 2, createdCount: 1))
        #expect(Array(block.sortedCycles.prefix(3).map(\.id)) == Array(ids.prefix(3)))
        #expect(block.sortedCycles[3].id != ids[3])
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "W4"])
    }

    @Test("re-materialize with every week trained changes nothing and keeps a trailing cycle last")
    func sr_fc5bbb90_ak_hs74_rematerializeAllTrainedIsNoop() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 3, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let trailing = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let last = try #require(block.sortedCycles.first { $0.name == "W3" })
        let lastDay = try #require(last.sortedDays.first)
        _ = try completeSet(on: lastDay, context: context)
        let ids = block.sortedCycles.map(\.id)

        let result = BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)

        #expect(result == BlockPlanner.MaterializeResult(keptCount: 2, createdCount: 0))
        #expect(block.sortedCycles.map(\.id) == ids)
        #expect(block.sortedCycles.map(\.sortOrder) == [0, 1, 2, 3])
        #expect(block.sortedCycles.last?.id == trailing.id)
    }

    @Test("hasTrainingRecord ignores pre-created sets that were never completed")
    func sr_18c324ef_ak_hn2c_holdsTrainingDataIgnoresOpenSets() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 1, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        let day = try #require(block.sortedCycles.first?.sortedDays.first)
        let set = try completeSet(on: day, context: context)
        set.completedAt = nil
        set.weight = 0
        #expect(!day.hasTrainingRecord)
        // A weight without a stamp (rows from before `completedAt`) still counts.
        set.weight = 100
        #expect(day.hasTrainingRecord)
        set.weight = 0
        set.completedAt = day.date
        #expect(day.hasTrainingRecord)
    }

    // MARK: - Pending iterations at finish planning (#499)

    @Test("a fresh multi-week block reports its pending weeks until they are rolled out")
    func sr_ed1ae53d_ak_vjm0_pendingIterationsUntilMaterialized() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 4, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        #expect(BlockPlanner.cyclesWithPendingIterations(in: block).map(\.name) == ["W1"])
        #expect(BlockPlanner.pendingIterationCount(in: block) == 3)

        let created = BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar)

        #expect(created == 3)
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "W4"])
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
        // Idempotent: nothing left to expand.
        #expect(BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar) == 0)
        #expect(block.cycles.count == 4)
    }

    @Test("only-the-planned-weeks sets pending cycles to one iteration so nothing is asked again")
    func sr_ed1ae53d_ak_nvc2_dropPendingIterations() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 3, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        BlockPlanner.dropPendingIterations(in: block, context: context)
        #expect(block.sortedCycles.map(\.iterations) == [1])
        #expect(block.cycles.count == 1)
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
    }

    @Test("raising iterations after rolling out counts only the missing weeks")
    func sr_ed1ae53d_ak_jrht_pendingAfterRaisingIterations() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 3, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
        template.iterations = 5
        #expect(BlockPlanner.pendingIterationCount(in: block) == 2)

        BlockPlanner.dropPendingIterations(in: block, context: context)
        #expect(template.iterations == 3)
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)

        template.iterations = 5
        #expect(BlockPlanner.expandPendingIterations(in: block, context: context, calendar: calendar) == 4)
        #expect(block.sortedCycles.map(\.name) == ["W1", "W2", "W3", "W4", "W5"])
    }

    @Test("hand-added weeks are one week each and don't ask for more")
    func sr_ed1ae53d_ak_zwg2_addedCyclesAreNotPending() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 4, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        for _ in 0..<3 { _ = BlockPlanner.addCycle(to: block, context: context, calendar: calendar) }
        #expect(block.sortedCycles.map(\.iterations) == [4, 1, 1, 1])
        // Only the last authored cycle could be a pattern still to roll out — and it is one week.
        #expect(BlockPlanner.pendingIterationCount(in: block) == 0)
    }

    @Test("a ride started from the Ride tab is never copied into new weeks")
    func sr_fc5bbb90_ak_jst5_freeRideIsNoTemplateDay() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 2, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)
        let ride = TrainingDay()
        ride.date = monday
        ride.rideOrigin = .free
        ride.sortOrder = 9
        ride.cycle = template
        context.insert(ride)
        try context.save()

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)

        let generated = try #require(block.sortedCycles.last)
        #expect(generated.days.count == 2)
        #expect(generated.days.allSatisfy { $0.rideOrigin == nil })
    }

    @Test("single-week blocks and blocks without template days have nothing pending")
    func sr_ed1ae53d_ak_zwg2_noPendingIterations() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let single = try makePlannedBlock(
            iterations: 1, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        #expect(BlockPlanner.pendingIterationCount(in: single) == 0)
        let empty = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Empty", startDate: monday, weekdays: [], iterations: 4),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        #expect(BlockPlanner.pendingIterationCount(in: empty) == 0)
    }

    // MARK: - Delete guard & root

    @Test("createBlock marks the first cycle as root")
    func sr_650d6f41_ak_mqwg_createBlockMarksRoot() throws {
        let (container, profile) = try makeStore()
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: container.mainContext, snapshots: [], calendar: calendar
        )
        #expect(block.sortedCycles.first?.isRoot == true)
        #expect(block.cycles.filter(\.isRoot).count == 1)
    }

    @Test("canDeleteCycle protects the root, allows iterations")
    func sr_650d6f41_ak_mqwg_canDeleteCycleProtectsRoot() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        #expect(BlockPlanner.canDeleteCycle(root, in: block) == false)

        let iteration = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(BlockPlanner.canDeleteCycle(iteration, in: block) == true)
    }

    @Test("canDeleteCycle allows generated cycles")
    func sr_650d6f41_ak_mqwg_canDeleteCycleAllowsGenerated() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 3, type: .none, config: ProgressionConfig(),
            in: context, profile: profile
        )
        let template = try #require(block.sortedCycles.first)

        BlockPlanner.materialize(template, in: block, context: context, calendar: calendar)
        let generated = block.cycles.filter { $0.generatedFromCycleId != nil }
        #expect(!generated.isEmpty)
        #expect(generated.allSatisfy { BlockPlanner.canDeleteCycle($0, in: block) })
    }

    @Test("deleteCycle refuses the root so the block is never emptied")
    func sr_650d6f41_ak_mqwg_deleteCycleRefusesRoot() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)

        BlockPlanner.deleteCycle(root, from: block, context: context)
        #expect(block.cycles.count == 1)
        #expect(block.cycles.first?.id == root.id)
    }

    @Test("deleteCycle removes an iteration and re-packs sortOrder")
    func sr_650d6f41_ak_zrp2_deleteCycleRepacksSortOrder() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let w2 = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let w3 = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))

        BlockPlanner.deleteCycle(w2, from: block, context: context)
        #expect(block.sortedCycles.map(\.id) == [root.id, w3.id])
        #expect(block.sortedCycles.map(\.sortOrder) == [0, 1])
    }

    @Test("deleteCycle hands back its days' calendar entries, none when it refuses")
    func sr_db136c7f_ak_zfvg_deleteCycleReturnsCalendarEntries() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let week2 = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        for (index, day) in block.allDays.enumerated() {
            day.calendarEventIdentifier = "event-\(index)"
        }
        let expected = week2.sortedDays.compactMap(\.calendarEventIdentifier)
        #expect(expected.count == 2)

        let removed = BlockPlanner.deleteCycle(week2, from: block, context: context)
        #expect(removed == expected)
        #expect(block.cycles.count == 1)

        let refused = BlockPlanner.deleteCycle(root, from: block, context: context)
        #expect(refused.isEmpty)
        #expect(root.sortedDays.allSatisfy { $0.calendarEventIdentifier != nil })
    }

    @Test("deleteBlock deletes the block and hands back all its days' calendar entries")
    func sr_db136c7f_ak_txh4_deleteBlockReturnsCalendarEntries() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        _ = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let days = block.allDays
        for (index, day) in days.enumerated() where index != 1 {
            day.calendarEventIdentifier = "event-\(index)"
        }
        let expected = days.compactMap(\.calendarEventIdentifier)
        #expect(expected.count == days.count - 1)

        let removed = BlockPlanner.deleteBlock(block, context: context)
        #expect(removed == expected)
        #expect(try context.fetch(FetchDescriptor<TrainingBlock>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<TrainingDay>()).isEmpty)
    }

    @Test("Creating the weeks again hands back the replaced weeks' calendar entries (review 57)")
    func sr_db136c7f_ak_tmmx_rematerializeReturnsCalendarEntries() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = TrainingBlock()
        block.name = "Test"
        block.startDate = monday
        block.profile = profile
        context.insert(block)
        let root = TrainingCycle()
        root.isRoot = true
        root.name = "W1"
        root.iterations = 3
        root.block = block
        context.insert(root)
        let day = TrainingDay()
        day.date = monday
        day.cycle = root
        context.insert(day)
        let squat = Exercise()
        squat.name = "Squat"
        context.insert(squat)
        let planned = PlannedExercise()
        planned.exercise = squat
        planned.plannedSets = 3
        planned.plannedReps = 5
        planned.day = day
        context.insert(planned)
        BlockPlanner.materialize(root, in: block, context: context, calendar: calendar)
        for (index, day) in block.allDays.enumerated() { day.calendarEventIdentifier = "event-\(index)" }
        let generated = block.sortedCycles.dropFirst().flatMap(\.sortedDays).compactMap(\.calendarEventIdentifier)
        #expect(generated.count == 2)

        let again = BlockPlanner.materialize(root, in: block, context: context, calendar: calendar)
        #expect(Set(again.removedEventIdentifiers) == Set(generated))
        #expect(again.createdCount == 2)
    }

    @Test("Fewer training weekdays hand back the dropped day's calendar entry (review 57)")
    func sr_db136c7f_ak_hksy_rescheduleReturnsCalendarEntries() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Three days", startDate: monday, weekdays: [2, 4, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let days = block.allDays.sorted { $0.date < $1.date }
        for (index, day) in days.enumerated() { day.calendarEventIdentifier = "event-\(index)" }

        let removed = BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [2, 4], startDate: monday, context: context, calendar: calendar
        )
        #expect(removed == ["event-2"])
        #expect(block.allDays.count == 2)
    }

    @Test("Closing a block hands back the entries of its planned days from today on (review 57)")
    func sr_db136c7f_ak_pz4t_closeReturnsUpcomingCalendarEntries() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Four days", startDate: monday, weekdays: [2, 3, 5, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let days = block.allDays.sorted { $0.date < $1.date }
        #expect(days.count == 4)
        for (index, day) in days.enumerated() { day.calendarEventIdentifier = "event-\(index)" }
        days[0].status = .completed
        let today = try #require(calendar.date(byAdding: .hour, value: 15, to: days[2].date))

        let removed = BlockPlanner.close(block, today: today, context: context, calendar: calendar)
        #expect(removed == ["event-2", "event-3"])
        #expect(days.map(\.calendarEventIdentifier) == ["event-0", "event-1", nil, nil])
        #expect(block.isClosed == true)
        #expect(days.map(\.status) == [.completed, .planned, .planned, .planned])
    }

    @Test("addCycle after deleting an iteration progresses from the latest remaining cycle")
    func sr_bafdec6c_ak_hndh_addCycleAfterDeleteReusesNextName() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 1, type: .none, config: ProgressionConfig(),
            in: context, profile: profile
        )

        let w2 = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        BlockPlanner.deleteCycle(w2, from: block, context: context)

        // Re-adding after the delete must not collide on count-derived sortOrder/name.
        let rebuilt = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(rebuilt.name == "W2")
        #expect(rebuilt.generatedFromCycleId == nil)
        #expect(rebuilt.sortOrder == 1)
    }

    @Test("addCycle on an empty block returns nil and creates nothing")
    func sr_bafdec6c_ak_mghj_addCycleOnEmptyBlockReturnsNil() throws {
        let (container, _) = try makeStore()
        let context = container.mainContext
        let block = TrainingBlock()
        context.insert(block)

        #expect(BlockPlanner.addCycle(to: block, context: context) == nil)
        #expect(block.cycles.isEmpty)
    }

    @Test("legacy block without a root flag keeps its last authored cycle")
    func sr_650d6f41_ak_mhnx_legacyBlockWithoutRootFlag() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        root.isRoot = false // simulate a block created before the root flag existed

        #expect(BlockPlanner.canDeleteCycle(root, in: block) == false)

        let second = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(BlockPlanner.canDeleteCycle(root, in: block) == true)
        #expect(BlockPlanner.canDeleteCycle(second, in: block) == true)
    }

    @Test("Delete week is offered only for a later week with nothing trained")
    func sr_650d6f41_ak_kpjc_deleteWeekOnlyUntrained() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(
                name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1
            ),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let second = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let day = try #require(second.sortedDays.first)
        #expect(BlockPlanner.offersDeleteWeek(root, in: block) == false)
        #expect(BlockPlanner.offersDeleteWeek(second, in: block) == true)

        for status in [TrainingDayStatus.completed, .skipped] {
            day.status = status
            #expect(BlockPlanner.offersDeleteWeek(second, in: block) == false)
        }
        day.status = .planned

        // An open day with an empty row (a look) is not training; a recorded value is.
        let exercise = PlannedExercise()
        exercise.day = day
        day.exercises.append(exercise)
        context.insert(exercise)
        let set = LoggedSet()
        set.exercise = exercise
        exercise.loggedSets.append(set)
        context.insert(set)
        #expect(BlockPlanner.offersDeleteWeek(second, in: block) == true)
        set.weight = 60
        #expect(BlockPlanner.offersDeleteWeek(second, in: block) == false)
        // Imports keep the plain rule.
        #expect(BlockPlanner.canDeleteCycle(second, in: block) == true)
    }

    @Test("Delete week is not offered with a ride under way or a reopened one")
    func sr_650d6f41_ak_m1pk_deleteWeekKeepsOpenRide() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Hypertrophy", startDate: monday, weekdays: [2], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let second = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.cycle = second
        context.insert(ride)
        #expect(BlockPlanner.offersDeleteWeek(second, in: block))
        ride.startedAt = monday
        #expect(!BlockPlanner.offersDeleteWeek(second, in: block))
        ride.startedAt = nil
        ride.rideResult = RideResult(
            source: .trainer, startedAt: monday, finishedAt: monday.addingTimeInterval(3_600),
            durationSeconds: 3_600, avgPower: 200, avgHeartRate: nil
        )
        #expect(ride.status == .planned)
        #expect(!BlockPlanner.offersDeleteWeek(second, in: block))
    }

    @Test("Deleting a block names its sets and rides and keeps the rides from the Ride tab, by date")
    func sr_8b1213d5_ak_n38r_deleteBlockKeepsRideTabRides() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "Hypertrophy", startDate: monday, weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        #expect(BlockPlanner.deletionLoss(of: block).isEmpty)
        let week = try #require(block.sortedCycles.first)
        let strength = try #require(week.sortedDays.first)
        let slot = PlannedExercise()
        slot.day = strength
        context.insert(slot)
        for weight in [100.0, 0] {
            let set = LoggedSet()
            set.weight = weight
            set.exercise = slot
            context.insert(set)
        }
        func ride(_ offset: Int, origin: RideOrigin?) throws -> TrainingDay {
            let day = TrainingDay()
            day.sessionType = .cycling
            day.rideOrigin = origin
            day.date = try #require(calendar.date(byAdding: .day, value: offset, to: monday))
            day.status = .completed
            day.cycle = week
            context.insert(day)
            return day
        }
        _ = try ride(1, origin: nil)
        let late = try ride(5, origin: .free)
        let early = try ride(3, origin: .library)
        try context.save()
        let kept = [early.id, late.id]

        #expect(BlockPlanner.deletionLoss(of: block) == TrainingLoss(sets: 1, rides: 1))
        #expect(Set(RideTabStart.ridesToKeep(of: block).map(\.id)) == Set(kept))
        _ = BlockPlanner.deleteBlock(block, context: context)

        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        #expect(Set(days.map(\.id)) == Set(kept))
        let holder = try #require(try context.fetch(FetchDescriptor<TrainingBlock>()).first)
        #expect(holder.holdsFreeRides && holder.isClosed == true)
        #expect(holder.allDays.map(\.id) == kept)
        #expect(holder.startDate == early.date)

        // The container itself keeps nothing back.
        #expect(RideTabStart.ridesToKeep(of: holder).isEmpty)
    }

    // MARK: - Reschedule root cycle

    /// Adds a bare planned exercise to `day` (no exercise catalog entry details needed for these
    /// reschedule tests — only "does this day carry planned content").
    private func addExercise(to day: TrainingDay, profile: AthleteProfile, context: ModelContext) {
        let exercise = Exercise(); exercise.name = "Squat"; exercise.profile = profile
        context.insert(exercise)
        let planned = PlannedExercise()
        planned.exercise = exercise
        planned.day = day
        day.exercises.append(planned)
        context.insert(planned)
    }

    @Test("reschedule appends a day for a newly added weekday, keeping earlier day ids")
    func sr_c27824c8_ak_c52q_rescheduleAddsWeekday() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let before = root.sortedDays
        #expect(before.count == 2)

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [2, 4, 6], startDate: monday, context: context, calendar: calendar
        )

        let after = root.sortedDays
        #expect(after.count == 3)
        #expect(after.map { weekday($0.date) } == [2, 4, 6])
        #expect(after[0].id == before[0].id)
        #expect(after[1].id == before[1].id)
        #expect(block.defaultTrainingWeekdays == [2, 4, 6])
    }

    @Test("reschedule removes the trailing day for a dropped weekday")
    func sr_c27824c8_ak_g4b3_rescheduleRemovesWeekday() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [2, 4], startDate: monday, context: context, calendar: calendar
        )

        let after = root.sortedDays
        #expect(after.count == 2)
        #expect(after.map { weekday($0.date) } == [2, 4])
        #expect(block.defaultTrainingWeekdays == [2, 4])
    }

    @Test("reschedule shifts weekdays positionally, preserving day ids and their exercises")
    func sr_c27824c8_ak_dh3r_rescheduleShiftsWeekdaysPreservingExercises() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let before = root.sortedDays
        #expect(before.count == 3)
        addExercise(to: before[0], profile: profile, context: context)
        try context.save()
        let exerciseId = try #require(before[0].exercises.first?.id)

        // Mon/Wed/Fri -> Tue/Thu/Sat, same start date.
        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [3, 5, 7], startDate: monday, context: context, calendar: calendar
        )

        let after = root.sortedDays
        #expect(after.map(\.id) == before.map(\.id))
        #expect(after.map { weekday($0.date) } == [3, 5, 7])
        #expect(after[0].exercises.map(\.id) == [exerciseId])
    }

    @Test("reschedule with a new start date shifts every day by the same offset")
    func sr_c27824c8_ak_qfkj_rescheduleChangesStartDate() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let nextMonday = try #require(calendar.date(byAdding: .day, value: 7, to: monday))

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [2, 4], startDate: nextMonday, context: context, calendar: calendar
        )

        let expectedDates = [0, 2].map { calendar.date(byAdding: .day, value: $0, to: nextMonday) }
        #expect(root.sortedDays.map(\.date) == expectedDates.compactMap { $0 })
        #expect(block.startDate == calendar.startOfDay(for: nextMonday))
    }

    @Test("reschedule anchors the first day on the new start date's week, not the old one")
    func sr_c27824c8_ak_qfkj_rescheduleHonorsMondayAnchorFirstDayLaterInWeek() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        // Wed/Fri starting Monday June 1st -> June 3rd, June 5th.
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [4, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let nextMonday = try #require(calendar.date(byAdding: .day, value: 7, to: monday))

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [4, 6], startDate: nextMonday, context: context, calendar: calendar
        )

        let after = root.sortedDays
        #expect(after.map { weekday($0.date) } == [4, 6])
        #expect(after[0].date == calendar.date(byAdding: .day, value: 2, to: nextMonday))
        #expect(after[1].date == calendar.date(byAdding: .day, value: 4, to: nextMonday))
    }

    @Test("reschedule discards a removed day's exercises but keeps surviving days' exercises")
    func sr_c27824c8_ak_g4b3_rescheduleDiscardsExercisesOnRemovedDay() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4, 6], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let before = root.sortedDays
        #expect(before.count == 3)
        for day in before { addExercise(to: day, profile: profile, context: context) }
        try context.save()
        let removedDayId = before[2].id
        let removedExerciseId = try #require(before[2].exercises.first?.id)

        // Purely additive: [2,4,6] -> [2,4,6,7] never discards anything.
        #expect(!BlockPlanner.rescheduleWouldDiscardPlannedContent(
            of: block, weekdays: [2, 4, 6, 7], startDate: monday, calendar: calendar
        ))
        // Dropping the 3rd (Fri) day, which carries an exercise, is lossy.
        #expect(BlockPlanner.rescheduleWouldDiscardPlannedContent(
            of: block, weekdays: [2, 4], startDate: monday, calendar: calendar
        ))

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [2, 4], startDate: monday, context: context, calendar: calendar
        )

        let after = root.sortedDays
        #expect(after.count == 2)
        #expect(after.map(\.id) == before.prefix(2).map(\.id))
        #expect(after.allSatisfy { !$0.exercises.isEmpty })

        let remainingExercises = try context.fetch(FetchDescriptor<PlannedExercise>())
        #expect(!remainingExercises.contains { $0.id == removedExerciseId })
        let remainingDays = try context.fetch(FetchDescriptor<TrainingDay>())
        #expect(!remainingDays.contains { $0.id == removedDayId })
    }

    @Test("Saving the block form without a new schedule moves no day, also a moved one")
    func sr_c27824c8_ak_h789_unchangedScheduleMovesNothing() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let first = try #require(root.sortedDays.first)
        first.date = try #require(calendar.date(byAdding: .day, value: 1, to: monday))
        let dates = root.sortedDays.map(\.date)

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [4, 2], startDate: monday, context: context, calendar: calendar
        )
        #expect(root.sortedDays.map(\.date) == dates)
        #expect(!BlockPlanner.rescheduleWouldDiscardPlannedContent(
            of: block, weekdays: [4, 2], startDate: monday, calendar: calendar
        ))
    }

    @Test("Once a strength day of week 1 is trained, the schedule is fixed; a ridden ride doesn't fix it")
    func sr_c27824c8_ak_dzp7_trainedDayFixesSchedule() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        let root = try #require(block.sortedCycles.first)
        let ride = TrainingDay()
        ride.sessionType = .cycling
        ride.date = monday
        ride.status = .completed
        ride.cycle = root
        context.insert(ride)
        #expect(BlockPlanner.canChangeSchedule(block))

        let trained = try #require(root.sortedDays.first { !$0.isCycling })
        trained.status = .completed
        #expect(!BlockPlanner.canChangeSchedule(block))
        let dates = root.sortedDays.map(\.date)
        let nextMonday = try #require(calendar.date(byAdding: .day, value: 7, to: monday))
        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [3], startDate: nextMonday, context: context, calendar: calendar
        )
        #expect(root.sortedDays.map(\.date) == dates)
        #expect(block.startDate == calendar.startOfDay(for: monday))
        #expect(block.defaultTrainingWeekdays == [2, 4])
    }

    @Test("canRescheduleRootCycle guards extended and materialized blocks, and reschedule no-ops then")
    func sr_c27824c8_ak_ystk_canRescheduleGuardsMaterializedAndExtendedBlocks() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = BlockPlanner.createBlock(
            BlockPlanner.NewBlockSpec(name: "B", startDate: monday, weekdays: [2, 4], iterations: 1),
            profile: profile, context: context, snapshots: [], calendar: calendar
        )
        #expect(BlockPlanner.canRescheduleRootCycle(block))

        _ = try #require(BlockPlanner.addCycle(to: block, context: context, calendar: calendar))
        #expect(!BlockPlanner.canRescheduleRootCycle(block))

        let root = try #require(block.sortedCycles.first)
        let idsBefore = root.sortedDays.map(\.id)
        let datesBefore = root.sortedDays.map(\.date)
        let weekdaysBefore = block.defaultTrainingWeekdays

        BlockPlanner.rescheduleRootCycle(
            of: block, weekdays: [3, 5, 7], startDate: monday, context: context, calendar: calendar
        )
        #expect(root.sortedDays.map(\.id) == idsBefore)
        #expect(root.sortedDays.map(\.date) == datesBefore)
        #expect(block.defaultTrainingWeekdays == weekdaysBefore)

        // A materialized block is also guarded (multiple cycles, same as a plain "Add cycle").
        let materializedBlock = try makePlannedBlock(
            iterations: 2, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        let template = try #require(materializedBlock.sortedCycles.first)
        BlockPlanner.materialize(template, in: materializedBlock, context: context, calendar: calendar)
        #expect(!BlockPlanner.canRescheduleRootCycle(materializedBlock))

        let templateIdsBefore = template.sortedDays.map(\.id)
        BlockPlanner.rescheduleRootCycle(
            of: materializedBlock, weekdays: [3, 5, 7], startDate: monday, context: context, calendar: calendar
        )
        #expect(template.sortedDays.map(\.id) == templateIdsBefore)
    }

    // MARK: - Days & names

    @Test("nextCycleName increments a trailing number")
    func sr_bafdec6c_ak_qdpt_cycleNames() {
        #expect(BlockPlanner.nextCycleName(after: "W1") == "W2")
        #expect(BlockPlanner.nextCycleName(after: "Week 9") == "Week 10")
        #expect(BlockPlanner.nextCycleName(after: "Intro") == "Intro")
    }
}

// Blind spots a mutation run found (`scripts/mutation-testing`).
extension BlockPlannerTests {
    @Test("a single week still to roll out counts as pending")
    func sr_ed1ae53d_ak_vjm0_onePendingIteration() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext
        let block = try makePlannedBlock(
            iterations: 2, type: .none, config: ProgressionConfig(), in: context, profile: profile
        )
        #expect(BlockPlanner.cyclesWithPendingIterations(in: block).map(\.name) == ["W1"])
        #expect(BlockPlanner.pendingIterationCount(in: block) == 1)
    }

    @Test("weeks between two cycles count from first day to first day, never backwards")
    func sr_bafdec6c_ak_q0y3_weeksBetweenCycles() throws {
        let (container, _) = try makeStore()
        let context = container.mainContext
        func week(startingAfter days: Int) throws -> TrainingCycle {
            let cycle = TrainingCycle()
            context.insert(cycle)
            let day = TrainingDay()
            day.date = try #require(calendar.date(byAdding: .day, value: days, to: monday))
            day.cycle = cycle
            context.insert(day)
            return cycle
        }
        let first = try week(startingAfter: 0)
        let third = try week(startingAfter: 14)
        try context.save()
        #expect(BlockPlanner.weeksBetween(first, third, calendar: calendar) == 2)
        #expect(BlockPlanner.weeksBetween(third, first, calendar: calendar) == 0)
        #expect(BlockPlanner.weeksBetween(first, first, calendar: calendar) == 0)
    }
}
