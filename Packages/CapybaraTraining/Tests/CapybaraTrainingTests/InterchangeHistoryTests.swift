import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The history import (issue #590): a `capybara.plan` with `kind: "history"` passes the strict
/// check, becomes closed blocks with trained days and logged sets that the statistics read like
/// sets logged in the app, and can't be imported twice.
@Suite("InterchangeHistory")
@MainActor
struct InterchangeHistoryTests {

    // MARK: - Fixture

    /// The example of `docs/interchange/plan-v1.md` › "History", verbatim: two weeks in September
    /// 2025 (at +01:00, the tests' time zone), a skipped day, a set without RPE, a timed exercise and a new main lift.
    static let example = #"""
    {
      "format" : "capybara.plan",
      "formatVersion" : 1,
      "kind" : "history",
      "createdBy" : "Claude",
      "source" : "Training 2025.xlsx",
      "newExercises" : [
        { "key" : "bench", "name" : "Bench Press", "kind" : "main_lift", "categoryName" : "Main Lifts",
          "muscleShares" : { "chest" : 0.5, "triceps" : 0.3, "shoulders" : 0.2 } }
      ],
      "blocks" : [
        {
          "name" : "Autumn 2025",
          "note" : "From Training 2025.xlsx, sheet Autumn",
          "weeks" : [
            {
              "name" : "W1",
              "days" : [
                {
                  "date" : "2025-09-01T12:00:00.000+01:00",
                  "exercises" : [
                    {
                      "exerciseId" : "C0FFEE00-0000-4000-8000-000000000001",
                      "sets" : [
                        { "reps" : 5, "weight" : 140, "rpe" : 7 },
                        { "reps" : 5, "weight" : 145, "rpe" : 8 },
                        { "reps" : 3, "weight" : 150 }
                      ]
                    },
                    {
                      "exerciseId" : "C0FFEE00-0000-4000-8000-000000000004",
                      "sets" : [ { "durationSeconds" : 60 } ]
                    }
                  ]
                },
                {
                  "date" : "2025-09-03T12:00:00.000+01:00",
                  "note" : "Bench",
                  "exercises" : [
                    {
                      "newExerciseKey" : "bench",
                      "sets" : [ { "reps" : 5, "weight" : 100, "rpe" : 8 } ]
                    },
                    {
                      "exerciseId" : "C0FFEE00-0000-4000-8000-000000000002",
                      "sets" : [ { "reps" : 8, "weight" : 10, "rpe" : 8.5 }, { "reps" : 6 } ]
                    }
                  ]
                }
              ]
            },
            {
              "name" : "Deload",
              "deload" : true,
              "days" : [
                { "date" : "2025-09-08T12:00:00.000+01:00", "skipped" : true }
              ]
            }
          ]
        }
      ]
    }
    """#

    static var calendar: Calendar { InterchangePlanValidatorTests.calendar }
    static var now: Date { InterchangePlanValidatorTests.now }

    static func fixture() throws -> InterchangeHistoryPlan {
        try InterchangeHistoryPlan.decode(Data(example.utf8), calendar: calendar).get()
    }

    static func validate(
        _ plan: InterchangeHistoryPlan, library: InterchangePlanLibrary? = nil
    ) -> InterchangeHistoryValidation {
        InterchangeHistoryValidator.validate(
            plan, library: library ?? InterchangePlanValidatorTests.library, now: now, calendar: calendar
        )
    }

    static func codes(_ validation: InterchangeHistoryValidation) -> [InterchangePlanIssue.Code] {
        validation.errors.map(\.code)
    }

    static func date(_ text: String) throws -> Date {
        try InterchangeExportEncoder.makeDecoder().decode(Date.self, from: Data("\"\(text)\"".utf8))
    }

    // MARK: - Validation

    @Test("The documented example passes; the set without RPE is one warning")
    func sr_db73248b_ak_vbhg_exampleIsValid() throws {
        let validation = Self.validate(try Self.fixture())
        #expect(validation.errors.isEmpty)
        #expect(validation.warnings.map(\.code) == [.historySetsWithoutRPE])
        #expect(InterchangePlanKind.detect(Data(Self.example.utf8)) == .history)
    }

    @Test("Today and later aren't history")
    func sr_db73248b_ak_kx8f_dayNotPast() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[1].days[0].date = Self.now
        #expect(Self.codes(Self.validate(plan)).contains(.historyDayNotPast))
    }

    @Test("A history day before 1990 is refused (#891)")
    func sr_db73248b_ak_zgs1_dayBefore1990() throws {
        var plan = try Self.fixture()
        // A year 224 date as a mistyped file decodes it (the ISO parser refuses such a year).
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        plan.blocks[0].weeks[0].days[0].date = try #require(
            calendar.date(from: DateComponents(year: 224, month: 3, day: 5))
        )
        #expect(Self.codes(Self.validate(plan)).contains(.dateOutOfRange))
        #expect(!Self.codes(Self.validate(try Self.fixture())).contains(.dateOutOfRange))
    }

    @Test("Days ascend within a block, one per date")
    func sr_db73248b_ak_kx8f_dateOrder() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[0].days[1].date = try Self.date("2025-09-01T18:00:00.000+01:00")
        #expect(Self.codes(Self.validate(plan)).contains(.duplicateDate))
        plan.blocks[0].weeks[0].days[1].date = try Self.date("2025-08-30T00:00:00.000+01:00")
        #expect(Self.codes(Self.validate(plan)).contains(.datesNotAscending))
    }

    @Test("A week's days lie within seven days")
    func sr_db73248b_ak_kx8f_weekSpan() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[0].days[1].date = try Self.date("2025-09-08T12:00:00.000+01:00")
        plan.blocks[0].weeks[1].days[0].date = try Self.date("2025-09-09T12:00:00.000+01:00")
        #expect(Self.codes(Self.validate(plan)) == [.historyWeekTooLong])
    }

    @Test("A skipped day has no exercises, a trained day at least one")
    func sr_db73248b_ak_kx8f_skippedAndEmptyDays() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[1].days[0].exercises = plan.blocks[0].weeks[0].days[0].exercises
        #expect(Self.codes(Self.validate(plan)).contains(.historySkippedWithExercises))
        plan.blocks[0].weeks[1].days[0].skipped = nil
        plan.blocks[0].weeks[1].days[0].exercises = []
        #expect(Self.codes(Self.validate(plan)).contains(.historyDayEmpty))
    }

    @Test("Each set carries what its exercise measures")
    func sr_db73248b_ak_kx8f_setRules() throws {
        var plan = try Self.fixture()
        // Squat without kg, a hold without seconds, reps beyond 100, a bodyweight exercise with kg.
        plan.blocks[0].weeks[0].days[0].exercises?[0].sets[0].weight = nil
        plan.blocks[0].weeks[0].days[0].exercises?[1].sets[0].durationSeconds = nil
        plan.blocks[0].weeks[0].days[0].exercises?[0].sets[1].reps = 101
        plan.blocks[0].weeks[0].days[0].exercises?[0].sets[2].rpe = 5
        let codes = Self.codes(Self.validate(plan))
        #expect(codes.contains(.weightMissing))
        #expect(codes.contains(.durationMissing))
        #expect(codes.contains(.repsOutOfRange))
        #expect(codes.contains(.rpeOutOfRange))
    }

    @Test("No block may overlap a block in the app or another block of the file")
    func sr_db73248b_ak_cfsz_overlaps() throws {
        var library = InterchangePlanValidatorTests.library
        library.blockSpans = [
            .init(
                name: "App", firstDay: try Self.date("2025-09-08T00:00:00.000+01:00"),
                lastDay: try Self.date("2025-10-01T00:00:00.000+01:00")
            )
        ]
        let plan = try Self.fixture()
        #expect(Self.codes(Self.validate(plan, library: library)) == [.historyOverlapsBlock])

        var twice = plan
        twice.blocks.append(plan.blocks[0])
        #expect(Self.codes(Self.validate(twice)).contains(.historyBlocksOverlap))
    }

    @Test("Unknown exercises and a wrong kind are reported")
    func sr_db73248b_ak_cfsz_references() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[0].days[0].exercises?[0].exerciseId = UUID()
        plan.kind = "block"
        let codes = Self.codes(Self.validate(plan))
        #expect(codes.contains(.unknownExercise))
        #expect(codes.contains(.invalidSchema))
    }

    // MARK: - Import

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let squat: Exercise
        var context: ModelContext { container.mainContext }

        func library() throws -> InterchangePlanLibrary {
            InterchangePlanLibrary.make(
                profile: profile,
                exercises: try context.fetch(FetchDescriptor<Exercise>()),
                categories: try context.fetch(FetchDescriptor<ExerciseCategory>()),
                blocks: try context.fetch(FetchDescriptor<TrainingBlock>()),
                snapshots: try context.fetch(FetchDescriptor<StrengthSnapshot>())
            )
        }
    }

    private func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)
        let category = ExerciseCategory()
        category.name = "Main Lifts"
        category.profile = profile
        context.insert(category)
        func add(_ id: String, _ name: String, kind: ExerciseKind, target: SetTarget, load: SetLoad) -> Exercise {
            let exercise = Exercise()
            exercise.id = InterchangePlanValidatorTests.id(id)
            exercise.name = name
            exercise.kind = kind
            exercise.target = target
            exercise.load = load
            exercise.profile = profile
            context.insert(exercise)
            return exercise
        }
        let squat = add(InterchangePlanFixture.squatID, "Squat", kind: .mainLift, target: .reps, load: .loaded)
        _ = add(InterchangePlanFixture.pullUpID, "Pull-Up", kind: .accessory, target: .reps, load: .bodyweightPlus)
        _ = add(InterchangePlanFixture.plankID, "Plank", kind: .accessory, target: .time, load: .bodyweight)
        try context.save()
        return Graph(container: container, profile: profile, squat: squat)
    }

    private func importExample(_ graph: Graph) throws -> TrainingBlock {
        let validation = Self.validate(try Self.fixture(), library: try graph.library())
        #expect(validation.errors.isEmpty)
        let validated = try #require(validation.validatedHistory)
        let ids = try InterchangeHistoryImporter.importHistory(
            validated, profileID: graph.profile.id, container: graph.container, calendar: Self.calendar
        )
        #expect(ids.count == 1)
        let id = try #require(ids.first)
        return try #require(try graph.context.fetch(FetchDescriptor<TrainingBlock>()).first { $0.id == id })
    }

    @Test("A past block arrives closed, with trained and skipped days and its logged sets")
    func sr_db73248b_ak_dpq5_importsClosedBlock() throws {
        let graph = try makeGraph()
        let block = try importExample(graph)

        #expect(block.name == "Autumn 2025")
        #expect(BlockLifecycle.isClosed(block.lifecycleCandidate))
        #expect(block.startDate == Self.calendar.startOfDay(for: try Self.date("2025-09-01T00:00:00.000+01:00")))
        #expect(block.sortedCycles.map(\.name) == ["W1", "Deload"])
        #expect(block.sortedCycles.last?.isDeload == true)
        let days = block.allDays
        #expect(days.map(\.status) == [.completed, .completed, .skipped])
        #expect(days[0].note == "From Training 2025.xlsx, sheet Autumn")
        #expect(days[1].note == "Bench")

        let squat = try #require(days[0].sortedExercises.first)
        #expect(squat.sortedLoggedSets.map(\.weight) == [140, 145, 150])
        #expect(squat.sortedLoggedSets.map(\.rpe) == [7, 8, nil])
        #expect(squat.performedSets.count == 3)
        // The plan mirrors what was done, the kg lifted included, also for a main lift (data
        // review M2): its weight isn't recomputed from a 1RM nobody planned with.
        #expect(squat.resolvedSetPlans.map(\.reps) == [5, 5, 3])
        #expect(squat.resolvedSetPlans.map(\.weight) == [140, 145, 150])
        // Noon of the day, one minute apart, in order.
        let times = squat.sortedLoggedSets.compactMap(\.completedAt)
        #expect(times.count == 3)
        #expect(Self.calendar.component(.hour, from: times[0]) == 12)
        #expect(times == times.sorted())

        let plank = try #require(days[0].sortedExercises.last)
        #expect(plank.sortedLoggedSets.first?.durationSeconds == 60)
        #expect(plank.performedSets.count == 1)

        let pullUp = try #require(days[1].sortedExercises.last)
        #expect(pullUp.sortedLoggedSets.map(\.weight) == [10, 0])
        #expect(pullUp.performedSets.count == 2)
    }

    @Test("Statistics read the imported sets; a new exercise joins the library")
    func sr_db73248b_ak_dpq5_countsInStatistics() throws {
        let graph = try makeGraph()
        _ = try importExample(graph)

        // A fresh context, so the relationships include what the import saved elsewhere.
        let context = ModelContext(graph.container)
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let squat = try #require(exercises.first { $0.id == graph.squat.id })
        #expect(PersonalBest.best(for: squat, reps: 3) == 150)
        #expect(PersonalBest.best(for: squat, reps: 5) == 145)
        let bench = try #require(exercises.first { $0.name == "Bench Press" })
        #expect(bench.kind == .mainLift)
        #expect(PersonalBest.best(for: bench, reps: 5) == 100)
    }

    @Test("The same file can't be imported twice")
    func sr_db73248b_ak_cfsz_noSecondImport() throws {
        let graph = try makeGraph()
        _ = try importExample(graph)
        let again = Self.validate(try Self.fixture(), library: try graph.library())
        // The new exercise now exists too, so its name collides as well.
        #expect(Self.codes(again).contains(.historyOverlapsBlock))
    }

    @Test("The preview summary counts days and sets and names the heaviest main-lift sets")
    func sr_db73248b_ak_dpq5_summary() throws {
        let validated = try #require(Self.validate(try Self.fixture()).validatedHistory)
        let summary = InterchangeHistorySummary(validated, library: InterchangePlanValidatorTests.library)
        #expect(summary.source == "Training 2025.xlsx")
        #expect(summary.blocks.count == 1)
        #expect(summary.blocks.first?.trainedDays == 2)
        #expect(summary.blocks.first?.skippedDays == 1)
        #expect(summary.totalSets == 7)
        #expect(summary.newExerciseNames == ["Bench Press"])
        #expect(summary.topSets.map(\.exerciseName) == ["Squat", "Bench Press"])
        #expect(summary.topSets.first?.weightKg == 150)
    }

    // MARK: - Several blocks in one file

    /// `block` once more, `days` later, under another name.
    private static func laterCopy(
        of block: InterchangeHistoryPlan.Block, days: Int, name: String
    ) -> InterchangeHistoryPlan.Block {
        var copy = block
        copy.name = name
        for week in copy.weeks.indices {
            for day in copy.weeks[week].days.indices {
                copy.weeks[week].days[day].date.addTimeInterval(Double(days) * 86_400)
            }
        }
        return copy
    }

    @Test("Blocks that follow each other in one file don't overlap")
    func sr_db73248b_ak_cfsz_consecutiveBlocksAreValid() throws {
        var plan = try Self.fixture()
        plan.blocks.append(Self.laterCopy(of: plan.blocks[0], days: 28, name: "Winter 2025"))
        #expect(!Self.codes(Self.validate(plan)).contains(.historyBlocksOverlap))
        #expect(Self.validate(plan).validatedHistory != nil)
    }

    @Test("Several blocks of one file arrive in the file's order")
    func sr_db73248b_ak_dpq5_importKeepsBlockOrder() throws {
        let graph = try makeGraph()
        var plan = try Self.fixture()
        plan.blocks.append(Self.laterCopy(of: plan.blocks[0], days: 28, name: "Winter 2025"))
        let validated = try #require(Self.validate(plan, library: try graph.library()).validatedHistory)
        let ids = try InterchangeHistoryImporter.importHistory(
            validated, profileID: graph.profile.id, container: graph.container, calendar: Self.calendar
        )
        let blocks = try graph.context.fetch(FetchDescriptor<TrainingBlock>())
        let imported = ids.compactMap { id in blocks.first { $0.id == id } }
        #expect(imported.map(\.name) == ["Autumn 2025", "Winter 2025"])
        #expect(imported.map(\.sortOrder) == [0, 1])
    }

    @Test("A heavy single counts as a main lift's top set")
    func sr_db73248b_ak_dpq5_summaryCountsSingles() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[0].days[0].exercises?[0].sets[2].reps = 1
        plan.blocks[0].weeks[0].days[0].exercises?[0].sets[2].weight = 160
        let validated = try #require(Self.validate(plan).validatedHistory)
        let summary = InterchangeHistorySummary(validated, library: InterchangePlanValidatorTests.library)
        #expect(summary.topSets.first?.weightKg == 160)
        #expect(summary.topSets.first?.reps == 1)
    }

    // MARK: - Frozen 1RMs (data review M2)

    private func addSnapshot(_ graph: Graph, at text: String, squat: Double) throws -> StrengthSnapshot {
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = try Self.date(text)
        snapshot.oneRepMaxes = [graph.squat.id: squat]
        snapshot.profile = graph.profile
        graph.context.insert(snapshot)
        try graph.context.save()
        return snapshot
    }

    private func benchID(_ graph: Graph) throws -> UUID {
        try #require(try graph.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Bench Press" }).id
    }

    @Test("A block before the first 1RM entry freezes estimates from its own sets, not today's 1RM")
    func sr_db73248b_ak_dmmr_noOneRepMaxFromTheFuture() throws {
        let graph = try makeGraph()
        _ = try addSnapshot(graph, at: "2026-03-01T00:00:00.000+01:00", squat: 200)
        let block = try importExample(graph)
        // Squat: 145 × 5 @ 8 → 145 / 0.811 = 178.8 → 179; the RPE-less 150 × 3 counts as RPE 10
        // (162.7) and loses. Bench: 100 × 5 @ 8 → 123.3 → 123.5.
        let bench = try benchID(graph)
        #expect(block.plannedOneRepMaxes[graph.squat.id] == 179)
        #expect(block.plannedOneRepMaxes[bench] == 123.5)
    }

    @Test("A 1RM entered on or before the block's start is frozen; a lift it lacks is estimated")
    func sr_db73248b_ak_dmmr_recordedOneRepMaxWins() throws {
        let graph = try makeGraph()
        _ = try addSnapshot(graph, at: "2025-08-01T00:00:00.000+01:00", squat: 170)
        let block = try importExample(graph)
        let bench = try benchID(graph)
        #expect(block.plannedOneRepMaxes[graph.squat.id] == 170)
        #expect(block.plannedOneRepMaxes[bench] == 123.5)
    }

    @Test("The plan line of an imported day is the weight lifted, not one computed from a 1RM")
    func sr_db73248b_ak_dmmr_planLineMirrorsTheRecords() throws {
        let graph = try makeGraph()
        _ = try addSnapshot(graph, at: "2026-03-01T00:00:00.000+01:00", squat: 200)
        let block = try importExample(graph)
        let exercises = try graph.context.fetch(FetchDescriptor<Exercise>())
        let snapshots = try graph.context.fetch(FetchDescriptor<StrengthSnapshot>())
        let point = try #require(LiftProgression.points(
            in: block, exerciseID: graph.squat.id, allMetrics: exercises, snapshots: snapshots
        ).first)
        // The heaviest planned row is the RPE-less 150 × 3: no RPE, so no computed weight (N1),
        // and the row's own 150 kg stands.
        #expect(point.plannedWeight == 150)
    }

    @Test("Blocks imported before the fix get their 1RMs and plan weights repaired; again it changes nothing")
    func sr_db73248b_ak_kq6g_repairsOldImports() throws {
        let graph = try makeGraph()
        let earliest = try addSnapshot(graph, at: "2026-03-01T00:00:00.000+01:00", squat: 200)
        let block = try importExample(graph)
        // As the import used to write it: the earliest (future) 1RM, main-lift rows without kg.
        block.plannedOneRepMaxes = earliest.oneRepMaxes
        let squat = try #require(block.allDays.first?.sortedExercises.first)
        squat.updateSetPlans(squat.resolvedSetPlans.map { plan in
            var row = plan
            row.weight = nil
            return row
        })
        try graph.context.save()

        #expect(InterchangeHistoryOneRepMaxes.repairImportedBlocks(context: graph.context, calendar: Self.calendar))
        #expect(block.plannedOneRepMaxes[graph.squat.id] == 179)
        #expect(squat.resolvedSetPlans.map(\.weight) == [140, 145, 150])
        // Repaired blocks no longer match; running again changes nothing.
        let repaired = block.plannedOneRepMaxes
        #expect(InterchangeHistoryOneRepMaxes.repairImportedBlocks(context: graph.context, calendar: Self.calendar))
        #expect(block.plannedOneRepMaxes == repaired)
    }

    @Test("A block trained in the app is never taken for an imported one")
    func sr_db73248b_ak_kq6g_repairLeavesAppBlocksAlone() throws {
        let graph = try makeGraph()
        let earliest = try addSnapshot(graph, at: "2026-03-01T00:00:00.000+01:00", squat: 200)
        let block = try importExample(graph)
        block.plannedOneRepMaxes = earliest.oneRepMaxes
        // A set logged in the app carries its seconds, never the import's whole minutes.
        let set = try #require(block.allDays.first?.sortedExercises.first?.sortedLoggedSets.first)
        set.completedAt = set.completedAt?.addingTimeInterval(6 * 3_600 + 17)
        try graph.context.save()

        #expect(InterchangeHistoryOneRepMaxes.repairImportedBlocks(context: graph.context, calendar: Self.calendar))
        #expect(block.plannedOneRepMaxes == earliest.oneRepMaxes)
    }
}

// Blind spot a mutation run found (`scripts/mutation-testing`).
extension InterchangeHistoryTests {
    @Test("A variation whose base lift gets an estimate derives from it and gets none of its own")
    func sr_db73248b_ak_dmmr_variationDerivesFromEstimatedBase() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let block = TrainingBlock()
        block.startDate = try Self.date("2023-01-02T00:00:00.000+01:00")
        context.insert(block)
        let cycle = TrainingCycle(); cycle.block = block; context.insert(cycle)
        let day = TrainingDay(); day.cycle = cycle; day.date = block.startDate; day.status = .completed
        context.insert(day)
        let squat = Exercise(); squat.name = "Squat"; squat.kind = .mainLift
        context.insert(squat)
        let pause = Exercise(); pause.name = "Pause Squat"
        pause.oneRMBaseExerciseId = squat.id; pause.oneRMFactor = 0.9
        context.insert(pause)
        for (index, entry) in [(pause, 120.0), (squat, 140.0)].enumerated() {
            let slot = PlannedExercise(); slot.exercise = entry.0; slot.sortOrder = index; slot.day = day
            context.insert(slot)
            let set = LoggedSet(); set.setIndex = 0; set.reps = 5; set.weight = entry.1; set.rpe = 9
            set.completedAt = day.date
            set.exercise = slot
            context.insert(set)
        }
        try context.save()

        let pins = InterchangeHistoryOneRepMaxes.pins(for: block, snapshots: [], calendar: Self.calendar)
        #expect(pins[squat.id] != nil)
        #expect(pins[pause.id] == nil)
    }
}

extension InterchangeHistoryTests {
    @Test("A hold of 0 seconds is refused like a missing one")
    func sr_db73248b_ak_kx8f_zeroDurationIsRefused() throws {
        var plan = try Self.fixture()
        plan.blocks[0].weeks[0].days[0].exercises?[1].sets[0].durationSeconds = 0
        #expect(Self.codes(Self.validate(plan)).contains(.durationMissing))
    }
}
