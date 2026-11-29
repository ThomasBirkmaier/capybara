import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The Claude exchange export (issue #441): `InterchangeExportBuilder` over a real SwiftData
/// graph, the encoder's round trip, and the documented example fixture.
@Suite("InterchangeExport")
@MainActor
struct InterchangeExportTests {

    // MARK: - Fixture graph

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let otherProfile: AthleteProfile
        let squat: Exercise
        let row: Exercise
        let pullUp: Exercise
        let plank: Exercise
        let planningBlock: TrainingBlock
        let activeBlock: TrainingBlock
        let closedBlock: TrainingBlock
        let archivedBlock: TrainingBlock
        let completedDay: TrainingDay
        let skippedDay: TrainingDay
        let plannedDay: TrainingDay
        var context: ModelContext { container.mainContext }

        func fetchAll<T: PersistentModel>(_ type: T.Type) throws -> [T] {
            try context.fetch(FetchDescriptor<T>())
        }

        func build() throws -> InterchangeExport {
            let exercises = try fetchAll(Exercise.self)
            let snapshots = try fetchAll(StrengthSnapshot.self)
            let blocks = try fetchAll(TrainingBlock.self)
            return InterchangeExportBuilder.build(
                profile: profile,
                exercises: exercises,
                snapshots: snapshots,
                blocks: blocks,
                metadata: .init(exportedAt: InterchangeExportTests.date(100), appVersion: "1.0 (1)", unitPreference: .lb)
            )
        }
    }

    /// Whole-second instants so an ISO 8601 (millisecond) round trip is exact.
    static func date(_ day: Int, hour: Int = 12, second: Int = 0) -> Date {
        Date(timeIntervalSince1970: Double(20_000 + day) * 86_400 + Double(hour * 3_600 + second))
    }

    private static func exercise(
        _ name: String, kind: ExerciseKind, target: SetTarget = .reps, load: SetLoad = .loaded,
        sortOrder: Int, profile: AthleteProfile, context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.kind = kind
        exercise.target = target
        exercise.load = load
        exercise.sortOrder = sortOrder
        exercise.profile = profile
        context.insert(exercise)
        return exercise
    }

    private static func block(
        _ name: String, day: Int, profile: AthleteProfile, context: ModelContext
    ) -> (TrainingBlock, TrainingCycle) {
        let block = TrainingBlock()
        block.name = name
        block.startDate = date(day)
        block.createdAt = date(day - 1)
        block.profile = profile
        context.insert(block)
        let cycle = TrainingCycle()
        cycle.name = "Week 1"
        cycle.isRoot = true
        cycle.block = block
        context.insert(cycle)
        return (block, cycle)
    }

    private static func day(
        _ cycle: TrainingCycle, day: Int, sortOrder: Int, status: TrainingDayStatus, context: ModelContext
    ) -> TrainingDay {
        let trainingDay = TrainingDay()
        trainingDay.date = date(day, hour: 0)
        trainingDay.sortOrder = sortOrder
        trainingDay.status = status
        trainingDay.cycle = cycle
        context.insert(trainingDay)
        return trainingDay
    }

    private static func slot(
        _ exercise: Exercise, day: TrainingDay, sortOrder: Int, context: ModelContext
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.sortOrder = sortOrder
        slot.day = day
        context.insert(slot)
        return slot
    }

    private static func log(
        _ slot: PlannedExercise, index: Int, reps: Int = 0, weight: Double = 0, rpe: Double? = nil,
        duration: Double? = nil, completedAt: Date?, context: ModelContext
    ) {
        let set = LoggedSet()
        set.setIndex = index
        set.reps = reps
        set.weight = weight
        set.rpe = rpe
        set.durationSeconds = duration
        set.completedAt = completedAt
        set.exercise = slot
        context.insert(set)
    }

    private func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"; profile.createdAt = Self.date(0)
        context.insert(profile)
        let other = AthleteProfile(); other.name = "Other"; other.sortOrder = 1; other.createdAt = Self.date(0)
        context.insert(other)

        let category = ExerciseCategory(); category.name = "Main Lifts"; category.profile = profile
        context.insert(category)
        let squat = Self.exercise("Squat", kind: .mainLift, sortOrder: 0, profile: profile, context: context)
        squat.catalogKey = "capy.exercise.squat"
        squat.category = category
        squat.muscleShares = [.quads: 0.6, .glutes: 0.4]
        let highBar = Self.exercise("High-Bar Squat", kind: .variation, sortOrder: 1, profile: profile, context: context)
        highBar.oneRMBaseExerciseId = squat.id
        highBar.oneRMFactor = 0.9
        let row = Self.exercise("Lat Pulldown", kind: .accessory, sortOrder: 2, profile: profile, context: context)
        let pullUp = Self.exercise(
            "Pull-Up", kind: .accessory, load: .bodyweightPlus, sortOrder: 3, profile: profile, context: context
        )
        let plank = Self.exercise(
            "Plank", kind: .accessory, target: .time, load: .bodyweight, sortOrder: 4, profile: profile,
            context: context
        )
        _ = Self.exercise("Foreign", kind: .accessory, sortOrder: 0, profile: other, context: context)

        let entered = StrengthSnapshot()
        entered.effectiveDate = Self.date(1)
        entered.oneRepMaxes = [squat.id: 150]
        entered.profile = profile
        context.insert(entered)
        let projected = StrengthSnapshot()
        projected.effectiveDate = Self.date(20)
        projected.oneRepMaxes = [squat.id: 157.5]
        projected.oneRMSources = [squat.id: .projected]
        projected.profile = profile
        context.insert(projected)
        let foreignSnapshot = StrengthSnapshot(); foreignSnapshot.profile = other
        context.insert(foreignSnapshot)

        let (planningBlock, _) = Self.block("Planning", day: 40, profile: profile, context: context)
        planningBlock.isPlanningFinished = false

        let (activeBlock, activeCycle) = Self.block("Active", day: 10, profile: profile, context: context)
        activeBlock.defaultTrainingWeekdays = [2, 6]
        activeBlock.plannedOneRepMaxes = [squat.id: 150]
        activeCycle.progressionType = .moreWeight
        var config = ProgressionConfig(); config.rirDelta = -0.5
        activeCycle.progressionConfig = config

        let completed = Self.day(activeCycle, day: 10, sortOrder: 0, status: .completed, context: context)
        completed.note = "Felt strong"
        completed.startedAt = Self.date(10, hour: 18)
        completed.durationSeconds = 3_600
        completed.timeToFirstSetSeconds = 300
        completed.averageSetGapSeconds = 150
        completed.setGapSampleCount = 4

        let squatSlot = Self.slot(squat, day: completed, sortOrder: 0, context: context)
        squatSlot.updateSetPlans([SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 9, isAMRAP: true)])
        Self.log(squatSlot, index: 0, reps: 5, weight: 120, rpe: 8, completedAt: Self.date(10, hour: 18, second: 600),
                 context: context)
        Self.log(squatSlot, index: 1, reps: 8, weight: 120, rpe: 9.5,
                 completedAt: Self.date(10, hour: 18, second: 900), context: context)

        let swapSlot = Self.slot(row, day: completed, sortOrder: 1, context: context)
        swapSlot.loggedExercise = pullUp
        swapSlot.updateSetPlans([SetPlan(reps: 10, rpe: 8, weight: 60)])
        Self.log(swapSlot, index: 0, reps: 8, weight: 0, rpe: 8, completedAt: Self.date(10, hour: 18, second: 1_200),
                 context: context)
        Self.log(swapSlot, index: 1, reps: 6, weight: 10, rpe: 9, completedAt: Self.date(10, hour: 18, second: 1_400),
                 context: context)

        let plankSlot = Self.slot(plank, day: completed, sortOrder: 2, context: context)
        plankSlot.updateSetPlans([SetPlan(reps: 0, rpe: 0, durationSeconds: 60)])
        Self.log(plankSlot, index: 0, duration: 45, completedAt: Self.date(10, hour: 18, second: 1_800), context: context)

        let skippedSlot = Self.slot(row, day: completed, sortOrder: 3, context: context)
        skippedSlot.status = .skipped
        skippedSlot.updateSetPlans([SetPlan(reps: 12, rpe: 7, weight: 50)])
        Self.log(skippedSlot, index: 0, completedAt: nil, context: context)

        let skipped = Self.day(activeCycle, day: 12, sortOrder: 1, status: .skipped, context: context)
        let plannedDay = Self.day(activeCycle, day: 14, sortOrder: 2, status: .planned, context: context)
        _ = Self.slot(squat, day: plannedDay, sortOrder: 0, context: context)

        let (closedBlock, closedCycle) = Self.block("Closed", day: 2, profile: profile, context: context)
        closedBlock.isClosed = true
        _ = Self.day(closedCycle, day: 2, sortOrder: 0, status: .completed, context: context)

        let (archivedBlock, _) = Self.block("Archived", day: 1, profile: profile, context: context)
        archivedBlock.isArchived = true

        _ = Self.block("Foreign block", day: 5, profile: other, context: context)
        context.saveChanges()

        return Graph(
            container: container, profile: profile, otherProfile: other, squat: squat, row: row,
            pullUp: pullUp, plank: plank, planningBlock: planningBlock, activeBlock: activeBlock,
            closedBlock: closedBlock, archivedBlock: archivedBlock, completedDay: completed,
            skippedDay: skipped, plannedDay: plannedDay
        )
    }

    private func exportedBlock(_ export: InterchangeExport, _ model: TrainingBlock) throws -> InterchangeExport.Block {
        try #require(export.blocks.first { $0.id == model.id })
    }

    private func exportedDay(_ export: InterchangeExport, _ model: TrainingDay) throws -> InterchangeExport.Day {
        let days = export.blocks.flatMap(\.cycles).flatMap(\.days)
        return try #require(days.first { $0.id == model.id })
    }

    // MARK: - Header & filtering

    @Test("Header carries the format identifier, version and info fields")
    func sr_f97247fe_ak_qb2n_header() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        #expect(export.format == "capybara.export")
        #expect(export.formatVersion == 1)
        #expect(export.appVersion == "1.0 (1)")
        #expect(export.unitPreference == .lb)
        #expect(export.exportedAt == Self.date(100))
        #expect(export.profile.id == graph.profile.id)
        #expect(export.profile.name == "Lifter")
    }

    @Test("Only the own profile's exercises, snapshots and blocks are exported")
    func sr_f97247fe_ak_qb2n_ownProfileFilter() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        #expect(!export.exercises.contains { $0.name == "Foreign" })
        #expect(export.exercises.count == 5)
        #expect(export.oneRepMaxHistory.count == 2)
        #expect(!export.blocks.contains { $0.name == "Foreign block" })
        #expect(export.blocks.count == 4)
        // Sorted by start date.
        #expect(export.blocks.map(\.name) == ["Archived", "Closed", "Active", "Planning"])
    }

    // MARK: - Library & 1RM

    @Test("Exercises carry resolved axes, shares, category and variation base")
    func sr_f97247fe_ak_qb2n_exercises() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let squat = try #require(export.exercises.first { $0.id == graph.squat.id })
        #expect(squat.kind == .mainLift)
        #expect(squat.target == .reps)
        #expect(squat.load == .loaded)
        #expect(squat.catalogKey == "capy.exercise.squat")
        #expect(squat.categoryName == "Main Lifts")
        #expect(squat.muscleShares == ["quads": 0.6, "glutes": 0.4])
        let highBar = try #require(export.exercises.first { $0.name == "High-Bar Squat" })
        #expect(highBar.oneRepMaxBaseExerciseId == graph.squat.id)
        #expect(highBar.oneRepMaxFactor == 0.9)
        #expect(highBar.catalogKey == nil)
        let pullUp = try #require(export.exercises.first { $0.id == graph.pullUp.id })
        #expect(pullUp.load == .bodyweightPlus)
        let plank = try #require(export.exercises.first { $0.id == graph.plank.id })
        #expect(plank.target == .time)
        #expect(plank.load == .bodyweight)
        #expect(plank.muscleShares.isEmpty)
    }

    @Test("An exercise's own weight step is exported; absent when it follows the global step (#510)")
    func sr_f97247fe_ak_qb2n_exerciseWeightStep() throws {
        let graph = try makeGraph()
        graph.row.weightStepKg = 1
        let export = try graph.build()
        let row = try #require(export.exercises.first { $0.id == graph.row.id })
        #expect(row.weightStepKg == 1)
        let squat = try #require(export.exercises.first { $0.id == graph.squat.id })
        #expect(squat.weightStepKg == nil)
    }

    @Test("1RM history is date-ordered and tags each value entered/projected")
    func sr_f97247fe_ak_m6fs_oneRepMaxHistory() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let history = export.oneRepMaxHistory
        #expect(history.map(\.effectiveDate) == [Self.date(1), Self.date(20)])
        #expect(history[0].values == [.init(exerciseId: graph.squat.id, valueKg: 150, source: .entered)])
        #expect(history[1].values == [.init(exerciseId: graph.squat.id, valueKg: 157.5, source: .projected)])
    }

    // MARK: - Blocks

    @Test("Every block state maps to planning / active / closed")
    func sr_f97247fe_ak_m6fs_blockStates() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        #expect(try exportedBlock(export, graph.planningBlock).status == .planning)
        #expect(try exportedBlock(export, graph.activeBlock).status == .active)
        #expect(try exportedBlock(export, graph.closedBlock).status == .closed)
        let archived = try exportedBlock(export, graph.archivedBlock)
        #expect(archived.status == .closed)
        #expect(archived.isArchived)
    }

    @Test("Block carries weekdays, frozen 1RMs and the cycle progression")
    func sr_f97247fe_ak_m6fs_blockDetails() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let active = try exportedBlock(export, graph.activeBlock)
        #expect(active.trainingWeekdays == [2, 6])
        #expect(active.plannedOneRepMaxes == [.init(exerciseId: graph.squat.id, valueKg: 150)])
        let cycle = try #require(active.cycles.first)
        #expect(cycle.isRoot)
        #expect(cycle.iterations == 1)
        #expect(cycle.progression.type == .moreWeight)
        #expect(cycle.progression.config.rirDelta == -0.5)
        // Legacy cycle without an explicit accessory split follows the main progression.
        #expect(cycle.accessoryProgression == cycle.progression)
        #expect(cycle.days.map(\.id) == [graph.completedDay.id, graph.skippedDay.id, graph.plannedDay.id])
    }

    // MARK: - Days

    @Test("A completed day carries its times, the session type and the derived aggregates")
    func sr_f97247fe_ak_j9w0_completedDay() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let day = try exportedDay(export, graph.completedDay)
        #expect(day.sessionType == "strength")
        #expect(day.status == .completed)
        #expect(day.note == "Felt strong")
        #expect(day.startedAt == Self.date(10, hour: 18))
        #expect(day.durationSeconds == 3_600)
        #expect(day.timeToFirstSetSeconds == 300)
        #expect(day.averageSetGapSeconds == 150)
        #expect(day.setGapSampleCount == 4)
        // Only the loaded squat bears tonnage: 120 × 5 + 120 × 8.
        #expect(day.tonnageKg == 1_560)
        // 2 squat + 2 pull-up (0 kg added still counts) + 1 plank hold; the skipped slot's empty set doesn't.
        #expect(day.performedSetCount == 5)
        #expect(day.tonnageKg == graph.completedDay.loggedTonnage)
    }

    @Test("Skipped and planned days keep the session type and omit the unknown times")
    func sr_f97247fe_ak_j9w0_missingOptionalTimes() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        for model in [graph.skippedDay, graph.plannedDay] {
            let day = try exportedDay(export, model)
            #expect(day.sessionType == InterchangeExport.Day.strengthSessionType)
            #expect(day.startedAt == nil)
            #expect(day.durationSeconds == nil)
            #expect(day.timeToFirstSetSeconds == nil)
            #expect(day.averageSetGapSeconds == nil)
            #expect(day.setGapSampleCount == nil)
            #expect(day.tonnageKg == 0)
            #expect(day.performedSetCount == 0)
        }
        #expect(try exportedDay(export, graph.skippedDay).status == .skipped)
        #expect(try exportedDay(export, graph.plannedDay).status == .planned)

        // Unknown values are omitted, never written as `null`: only the completed day has a start.
        // The training load (#594) is a v2 row table, where unknown cells are `null` by design.
        var snapshot = export
        snapshot.trainingLoad = nil
        let json = try #require(String(data: InterchangeExportEncoder.encode(snapshot), encoding: .utf8))
        #expect(!json.contains("null"))
        #expect(json.components(separatedBy: #""startedAt""#).count - 1 == 1)
    }

    // MARK: - Exercise slots

    @Test("AMRAP plan rows and logged sets come through per set")
    func sr_f97247fe_ak_j9w0_amrapAndLoggedSets() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let slot = try #require(try exportedDay(export, graph.completedDay).exercises.first)
        #expect(slot.exerciseId == graph.squat.id)
        #expect(slot.loggedExerciseId == nil)
        #expect(slot.exerciseName == "Squat")
        #expect(slot.plannedSets.map(\.isAMRAP) == [false, true])
        #expect(slot.plannedSets.map(\.setIndex) == [0, 1])
        #expect(slot.plannedSets.map(\.reps) == [5, 5])
        #expect(slot.loggedSets.map(\.reps) == [5, 8])
        #expect(slot.loggedSets.map(\.weight) == [120, 120])
        #expect(slot.loggedSets.map(\.rpe) == [8, 9.5])
        #expect(slot.loggedSets.allSatisfy { !$0.isSkipped })
        #expect(slot.loggedSets.first?.completedAt == Self.date(10, hour: 18, second: 600))
    }

    @Test("A substituted slot names both exercises; bodyweight + weight sets keep their added weight")
    func sr_f97247fe_ak_j9w0_substitutionAndBodyweightPlus() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let slot = try exportedDay(export, graph.completedDay).exercises[1]
        #expect(slot.exerciseId == graph.row.id)
        #expect(slot.loggedExerciseId == graph.pullUp.id)
        #expect(slot.exerciseName == "Pull-Up")
        #expect(slot.plannedSets.first?.weight == 60)
        #expect(slot.loggedSets.map(\.weight) == [0, 10])
        // bodyweightPlus is performed on reps — an added weight of 0 is still a performed set.
        #expect(slot.loggedSets.map(\.isSkipped) == [false, false])
    }

    @Test("A .time set carries its hold duration")
    func sr_f97247fe_ak_j9w0_timeSet() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let slot = try exportedDay(export, graph.completedDay).exercises[2]
        #expect(slot.plannedSets.first?.durationSeconds == 60)
        #expect(slot.loggedSets.first?.durationSeconds == 45)
        #expect(slot.loggedSets.first?.isSkipped == false)
    }

    @Test("A skipped exercise keeps its status, plan and unperformed set")
    func sr_f97247fe_ak_j9w0_skippedExercise() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let slot = try exportedDay(export, graph.completedDay).exercises[3]
        #expect(slot.status == .skipped)
        #expect(slot.plannedSets.count == 1)
        #expect(slot.loggedSets.count == 1)
        #expect(slot.loggedSets.first?.isSkipped == true)
        #expect(slot.loggedSets.first?.completedAt == nil)
    }

    // MARK: - Encoding

    @Test("Encode → decode round-trips the whole export")
    func sr_f97247fe_ak_t8tt_roundTrip() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let data = try InterchangeExportEncoder.encode(export, timeZone: TimeZone(secondsFromGMT: 3_600) ?? .gmt)
        let decoded = try InterchangeExportEncoder.decode(data)
        #expect(decoded == export)
        // Deterministic: re-encoding the decoded value gives the same bytes.
        #expect(try InterchangeExportEncoder.encode(decoded, timeZone: TimeZone(secondsFromGMT: 3_600) ?? .gmt) == data)
    }

    @Test("Dates are ISO 8601 with milliseconds and a time-zone offset; keys are sorted")
    func sr_f97247fe_ak_t8tt_encodingShape() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let data = try InterchangeExportEncoder.encode(export, timeZone: TimeZone(secondsFromGMT: 3_600) ?? .gmt)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains(#""format" : "capybara.export""#))
        #expect(json.contains(#""sessionType" : "strength""#))
        // 20_100 days after the epoch at 12:00 UTC → 13:00 at +01:00.
        #expect(json.contains(#""exportedAt" : "2025-01-12T13:00:00.000+01:00""#))
        let appVersion = try #require(json.range(of: #""appVersion""#))
        let blocks = try #require(json.range(of: #""blocks""#))
        #expect(appVersion.lowerBound < blocks.lowerBound)
    }

    // MARK: - Documented fixture

    @Test("The documented example decodes")
    func sr_f97247fe_ak_t8tt_documentationFixture() throws {
        let data = Data(InterchangeExportFixture.documentationExample.utf8)
        let export = try InterchangeExportEncoder.decode(data)
        #expect(export.format == InterchangeExport.formatIdentifier)
        #expect(export.formatVersion == InterchangeExport.currentFormatVersion)
        #expect(export.unitPreference == .kg)
        #expect(export.exercises.count == 4)
        #expect(export.exercises.first { $0.name == "Pull-Up" }?.load == .bodyweightPlus)
        #expect(export.oneRepMaxHistory.last?.values.first?.source == .projected)
        let block = try #require(export.blocks.first)
        #expect(block.status == .active)
        let days = try #require(block.cycles.first?.days)
        #expect(days.map(\.sessionType) == ["strength", "strength"])
        let trained = days[0]
        #expect(trained.tonnageKg == 1_680)
        #expect(trained.performedSetCount == 3)
        #expect(trained.exercises[0].plannedSets.map(\.isAMRAP) == [false, true])
        #expect(trained.exercises[1].loggedExerciseId != nil)
        #expect(trained.exercises[2].status == .skipped)
        #expect(trained.exercises[2].plannedSets.first?.durationSeconds == 60)
        #expect(days[1].startedAt == nil)
        // Re-encoding the decoded fixture and decoding again is lossless.
        let reencoded = try InterchangeExportEncoder.encode(export)
        #expect(try InterchangeExportEncoder.decode(reencoded) == export)
    }

    @Test("Unknown session types and unknown keys are tolerated")
    func sr_f97247fe_ak_t8tt_toleratesUnknownValues() throws {
        let json = InterchangeExportFixture.documentationExample
            .replacingOccurrences(of: #""sessionType" : "strength""#, with: #""sessionType" : "cycling""#)
            .replacingOccurrences(of: #""appVersion" : "1.4 (52)","#, with: #""appVersion" : "1.4 (52)", "futureField" : 1,"#)
        let export = try InterchangeExportEncoder.decode(Data(json.utf8))
        let days = try #require(export.blocks.first?.cycles.first?.days)
        #expect(days.allSatisfy { $0.sessionType == "cycling" })
    }

    // MARK: - Cycling schema

    @Test("Strength days carry no cycling part and the reserved profile fields stay empty")
    func sr_f97247fe_ak_r20f_noCyclingFromBuilder() throws {
        let graph = try makeGraph()
        let export = try graph.build()
        let days = export.blocks.flatMap(\.cycles).flatMap(\.days)
        #expect(days.allSatisfy { $0.cycling == nil && $0.sessionType == "strength" })
        #expect(export.profile.power == nil)
        #expect(export.profile.maxHeartRate == nil)
        let json = try #require(String(data: InterchangeExportEncoder.encode(export), encoding: .utf8))
        #expect(!json.contains(#""cycling""#))
        #expect(!json.contains("ftpWatts"))
    }

    @Test("The power profile is exported as profile.power with the maximum heart rate (issue #462)")
    func sr_f97247fe_ak_r20f_powerProfileExported() throws {
        let graph = try makeGraph()
        let tested = Date(timeIntervalSince1970: 1_790_000_000)
        graph.profile.powerProfile = PowerProfile(
            sprintWatts: 980, anaerobicWatts: 520, mapWatts: 340, thresholdWatts: 275,
            maxHeartRate: 186, testedAt: tested
        )
        let export = try graph.build()
        let power = try #require(export.profile.power)
        #expect(power.sprintWatts == 980)
        #expect(power.anaerobicWatts == 520)
        #expect(power.mapWatts == 340)
        #expect(power.thresholdWatts == 275)
        #expect(power.testedAt == tested)
        #expect(export.profile.maxHeartRate == 186)
    }

    @Test("The export lists the interval library, built-in first, then the athlete's own (issue #463)")
    func sr_f97247fe_ak_r20f_rideTemplatesExported() throws {
        let graph = try makeGraph()
        #expect(try graph.build().rideTemplates == RideLibrary.templates)
        let own = RideTemplate(
            id: "custom-tempo", name: "Tempo", category: .custom,
            segments: [.init("Tempo", seconds: 1_200, power: RelativePowerTarget(.threshold, 80, 85))]
        )
        graph.profile.saveCustomRideTemplate(own)
        let export = try graph.build()
        #expect(export.rideTemplates?.last == own)
        #expect(export.rideTemplates?.count == RideLibrary.templates.count + 1)
        let json = try #require(String(data: InterchangeExportEncoder.encode(export), encoding: .utf8))
        #expect(json.contains(#""templateId""#) == false)
        #expect(json.contains(#""rideTemplates""#))
        #expect(json.contains(#""lowerPercent""#))
    }

    @Test("A week's ride percentage is exported with its cycle")
    func sr_f97247fe_ak_r20f_cycleRideScaleExported() throws {
        let graph = try makeGraph()
        let cycle = try #require(graph.activeBlock.sortedCycles.first)
        cycle.rideScalePercent = -10
        let export = try graph.build()
        let block = try #require(export.blocks.first { $0.name == "Active" })
        #expect(block.cycles.first?.rideScalePercent == -10)
        let planning = try #require(export.blocks.first { $0.name == "Planning" })
        #expect(planning.cycles.allSatisfy { $0.rideScalePercent == nil })
    }

    @Test("The documented cycling day decodes and round-trips")
    func sr_f97247fe_ak_r20f_cyclingDayRoundTrip() throws {
        let data = Data(InterchangeExportFixture.cyclingDayExample.utf8)
        let day = try InterchangeExportEncoder.makeDecoder().decode(InterchangeExport.Day.self, from: data)
        #expect(day.sessionType == InterchangeExport.Day.cyclingSessionType)
        #expect(day.exercises.isEmpty)
        let cycling = try #require(day.cycling)
        #expect(cycling.segments.map(\.mode) == [.free, .erg, .free])
        #expect(cycling.segments[1].power == [230, 245])
        #expect(cycling.segments[1].ergWatts == 238)
        #expect(cycling.segments[2].power == nil)
        let result = try #require(cycling.result)
        #expect(result.source == .trainer)
        #expect(result.avgPower == 201)
        #expect(result.powerSource == .pedals)
        #expect(result.cadenceSource == .trainer)
        #expect(result.segments.map(\.modeUsed) == [.free, .mixed, .free])
        #expect(result.segments[1].timeInTarget?.power == 0.97)
        #expect(result.segments[2].timeInTarget?.power == nil)
        #expect(result.samples?.intervalSeconds == 10)
        #expect(result.samples?.power == [118, 135, nil, 142])

        let reencoded = try InterchangeExportEncoder.makeEncoder(timeZone: .gmt).encode(day)
        let decoded = try InterchangeExportEncoder.makeDecoder().decode(InterchangeExport.Day.self, from: reencoded)
        #expect(decoded == day)
    }

    /// Issue #660: a date read from a file is written back unchanged, also where the parsed
    /// millisecond is the double just below it; other dates are still cut to the millisecond.
    @Test func sr_f97247fe_ak_t8tt_datesSurviveReadingAndWritingAgain() throws {
        let start = try #require(InterchangeExportEncoder.parseDate("2026-11-25T21:42:58.000+01:00"))
        for millisecond in 0..<1_000 {
            let written = InterchangeExportEncoder.formatDate(
                start.addingTimeInterval(Double(millisecond) / 1_000 + 0.000_7), timeZone: .gmt
            )
            let reread = try #require(InterchangeExportEncoder.parseDate(written))
            #expect(InterchangeExportEncoder.formatDate(reread, timeZone: .gmt) == written)
            #expect(written.hasSuffix(String(format: ".%03dZ", millisecond)), "\(written)")
        }
        let failing = try #require(InterchangeExportEncoder.parseDate("2026-11-25T21:42:58.956+01:00"))
        #expect(InterchangeExportEncoder.formatDate(failing, timeZone: .gmt) == "2026-11-25T20:42:58.956Z")
    }
}
