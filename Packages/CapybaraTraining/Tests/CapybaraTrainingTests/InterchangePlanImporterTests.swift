import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The plan import (issue #442) against a real SwiftData store: the documented example becomes a
/// Planning block with one cycle per week, dated days, every set row, frozen start 1RMs and the
/// new exercises — and a rejected or failing import leaves nothing behind.
@Suite("InterchangePlanImporter")
@MainActor
struct InterchangePlanImporterTests {

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let squat: Exercise
        let deadlift: Exercise
        let category: ExerciseCategory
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

        /// The imported block, fetched by id in the main context (the import saved elsewhere).
        func block(_ id: UUID) throws -> TrainingBlock {
            try #require(try context.fetch(FetchDescriptor<TrainingBlock>()).first { $0.id == id })
        }

        /// Runs the import the way the app does: own context, then re-fetch by id.
        func importPlan(_ plan: InterchangeValidatedPlan) throws -> TrainingBlock {
            let id = try InterchangePlanImporter.importPlan(
                plan, profileID: profile.id, container: container,
                calendar: InterchangePlanValidatorTests.calendar
            )
            return try block(id)
        }

        func count<T: PersistentModel>(_ type: T.Type) throws -> Int {
            try context.fetchCount(FetchDescriptor<T>())
        }
    }

    private static var calendar: Calendar { InterchangePlanValidatorTests.calendar }

    private func exercise(
        _ idString: String?, _ name: String, kind: ExerciseKind, target: SetTarget = .reps,
        load: SetLoad = .loaded, sortOrder: Int, profile: AthleteProfile, context: ModelContext
    ) throws -> Exercise {
        let exercise = Exercise()
        if let idString { exercise.id = try #require(UUID(uuidString: idString)) }
        exercise.name = name
        exercise.kind = kind
        exercise.target = target
        exercise.load = load
        exercise.sortOrder = sortOrder
        exercise.profile = profile
        context.insert(exercise)
        return exercise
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

        let squat = try exercise(
            InterchangePlanFixture.squatID, "Squat", kind: .mainLift, sortOrder: 0, profile: profile, context: context
        )
        squat.category = category
        _ = try exercise(
            InterchangePlanFixture.pullUpID, "Pull-Up", kind: .accessory, load: .bodyweightPlus,
            sortOrder: 1, profile: profile, context: context
        )
        _ = try exercise(
            InterchangePlanFixture.latPulldownID, "Lat Pulldown", kind: .accessory,
            sortOrder: 2, profile: profile, context: context
        )
        _ = try exercise(
            InterchangePlanFixture.plankID, "Plank", kind: .accessory, target: .time, load: .bodyweight,
            sortOrder: 3, profile: profile, context: context
        )
        let deadlift = try exercise(nil, "Deadlift", kind: .mainLift, sortOrder: 4, profile: profile, context: context)

        // The tracked 1RMs valid at the block start: the plan overrides Squat, Deadlift stays.
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21
        snapshot.oneRepMaxes = [squat.id: 175, deadlift.id: 220]
        snapshot.profile = profile
        context.insert(snapshot)

        // An existing block, so the new one sorts after it.
        let existing = TrainingBlock()
        existing.name = "Old"
        existing.sortOrder = 4
        existing.profile = profile
        context.insert(existing)
        try context.save()
        return Graph(container: container, profile: profile, squat: squat, deadlift: deadlift, category: category)
    }

    private func validated(_ plan: InterchangePlan, graph: Graph) throws -> InterchangeValidatedPlan {
        let validation = InterchangePlanValidator.validate(
            plan, library: try graph.library(), now: InterchangePlanValidatorTests.now, calendar: Self.calendar
        )
        #expect(validation.errors.isEmpty)
        return try #require(validation.validatedPlan)
    }

    private func importFixture(_ graph: Graph) throws -> TrainingBlock {
        let plan = try InterchangePlanValidatorTests.fixture()
        return try graph.importPlan(try validated(plan, graph: graph))
    }

    // MARK: - Structure

    @Test("One cycle per week, the first is root; dated days in order; scheduled until its first day")
    func sr_190ec78b_ak_prxy_structure() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)

        #expect(block.name == "Winter strength")
        #expect(block.profile?.id == graph.profile.id)
        // Issue #574: a Claude plan arrives scheduled, not as a draft — waiting for its first day,
        // running from it.
        #expect(block.isPlanningFinished)
        let firstDay = try #require(block.allDays.map(\.date).min())
        let dayBefore = firstDay.addingTimeInterval(-86_400)
        #expect(BlockLifecycle.isScheduled(block.lifecycleCandidate, today: dayBefore))
        #expect(!BlockLifecycle.isDraft(block.lifecycleCandidate))
        #expect(BlockLifecycle.isActive(block.lifecycleCandidate, today: firstDay))
        #expect(block.sortOrder == 5)
        #expect(block.defaultTrainingWeekdays == [2, 5])
        #expect(InterchangePlanValidator.dayLabel(block.startDate, calendar: Self.calendar) == "2026-12-07")

        let cycles = block.sortedCycles
        #expect(cycles.map(\.name) == ["W1", "W2", "Deload"])
        #expect(cycles.map(\.isRoot) == [true, false, false])
        #expect(cycles.map(\.sortOrder) == [0, 1, 2])
        #expect(cycles.allSatisfy { $0.iterations == 1 && $0.progressionType == .none })
        #expect(cycles.allSatisfy { $0.generatedFromCycleId == nil })

        let labels = block.allDays.map { InterchangePlanValidator.dayLabel($0.date, calendar: Self.calendar) }
        #expect(labels == ["2026-12-07", "2026-12-10", "2026-12-14", "2026-12-17", "2026-12-21", "2026-12-24"])
        #expect(block.allDays.allSatisfy { $0.date == Self.calendar.startOfDay(for: $0.date) })
        #expect(block.allDays.allSatisfy { $0.status == .planned && $0.iterationIndex == 0 })
        #expect(cycles.allSatisfy { $0.sortedDays.map(\.sortOrder) == [0, 1] })

        // Block note first, then the first day's own note; other days keep theirs only.
        let firstNote = try #require(block.allDays.first?.note)
        #expect(firstNote.hasPrefix("Goal: hold the squat top set"))
        #expect(firstNote.hasSuffix("\n\nWarm up the knee well first"))
        #expect(block.allDays[1].note.isEmpty)
    }

    @Test("A week's deload mark is kept as the plan says it, false included (review 56)")
    func sr_190ec78b_ak_prxy_deloadMarksAreKept() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.weeks[0].deload = false
        plan.weeks[1].deload = nil
        plan.weeks[2].deload = true
        let block = try graph.importPlan(try validated(plan, graph: graph))
        #expect(block.sortedCycles.map(\.isDeload) == [false, nil, true])
    }

    @Test("Set rows: base from the first row, overrides = every row, AMRAP, added weight, holds")
    func sr_190ec78b_ak_zywp_setRows() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        let days = block.allDays

        let squatW1 = try #require(days[0].sortedExercises.first)
        #expect(squatW1.exercise?.id == graph.squat.id)
        #expect(squatW1.note == "Top set, then backoff")
        #expect(squatW1.plannedSets == 4)
        #expect(squatW1.plannedReps == 3)
        #expect(squatW1.targetRPE == 8)
        #expect(squatW1.plannedWeightManual == nil)
        #expect(squatW1.setPlanOverrides.count == 4)
        #expect(squatW1.resolvedSetPlans.map(\.reps) == [3, 5, 5, 5])
        #expect(squatW1.resolvedSetPlans.map(\.rpe) == [8, 7.5, 7.5, 7.5])
        #expect(squatW1.resolvedSetPlans.allSatisfy { $0.weight == nil && !$0.isAMRAP })

        let squatW2 = try #require(days[2].sortedExercises.first)
        #expect(squatW2.resolvedSetPlans.map(\.isAMRAP) == [false, false, false, true])

        let pullUp = days[0].sortedExercises[1]
        #expect(pullUp.exercise?.load == .bodyweightPlus)
        #expect(pullUp.resolvedSetPlans.map(\.weight) == [10, 10, 10])
        #expect(pullUp.plannedWeightManual == 10)
        let pullUpDeload = days[4].sortedExercises[1]
        #expect(pullUpDeload.resolvedSetPlans.map(\.weight) == [0, 0, 0])

        let plank = days[0].sortedExercises[2]
        #expect(plank.exercise?.target == .time)
        #expect(plank.resolvedSetPlans.map(\.durationSeconds) == [45, 45])
        #expect(plank.resolvedSetPlans.allSatisfy { $0.reps == 0 && $0.weight == nil })
        #expect(plank.plannedDurationManual == 45)

        let lat = days[1].sortedExercises[1]
        #expect(lat.resolvedSetPlans.map(\.weight) == [60, 60, 60])
        #expect(days[1].sortedExercises.map(\.sortOrder) == [0, 1])
        #expect(days.map(\.exercises.count) == [3, 2, 3, 2, 3, 2])
    }

    @Test("Start 1RMs freeze on top of the 1RMs valid at the start; the history is untouched")
    func sr_190ec78b_ak_zywp_startOneRepMaxes() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        #expect(block.plannedOneRepMaxes[graph.squat.id] == 182.5)
        #expect(block.plannedOneRepMaxes[graph.deadlift.id] == 220)
        let snapshots = try graph.context.fetch(FetchDescriptor<StrengthSnapshot>())
        #expect(snapshots.count == 1)
        #expect(snapshots.first?.oneRepMaxes[graph.squat.id] == 175)
    }

    @Test("New exercises are created like the editor creates them")
    func sr_190ec78b_ak_xghk_newExercises() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        let paused = try #require(block.allDays[1].sortedExercises.first?.exercise)
        #expect(paused.name == "Paused Squat")
        #expect(paused.kind == .variation)
        #expect(paused.catalogKey == nil)
        #expect(paused.profile?.id == graph.profile.id)
        #expect(paused.measurementTargetRaw == nil) // reps = the kind default
        #expect(paused.loadModeRaw == nil)
        #expect(paused.oneRMBaseExerciseId == graph.squat.id)
        #expect(paused.oneRMFactor == 0.85)
        #expect(paused.strainFactor == nil)
        #expect(paused.muscleShares == [.quads: 0.5, .glutes: 0.3, .lowerBackErectors: 0.2])
        #expect(paused.category?.id == graph.category.id)
        #expect(paused.sortOrder == 5)
        #expect(OneRepMax.treatAsMainLift(paused))
        #expect(try graph.count(Exercise.self) == 6)
        // Every week's slot references the same new exercise.
        let slots = block.allDays.compactMap { $0.sortedExercises.first { $0.exercise?.name == "Paused Squat" } }
        #expect(slots.count == 3)
    }

    @Test("An unknown category creates the exercise uncategorized")
    func sr_190ec78b_ak_xghk_unknownCategory() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.newExercises?[0].categoryName = "Olympic"
        let validatedPlan = try validated(plan, graph: graph)
        #expect(validatedPlan.warnings.map(\.code) == [.unknownCategory])
        let summary = InterchangePlanSummary(validatedPlan, library: try graph.library())
        #expect(summary.newExercises.first?.categoryName == nil)
        let block = try graph.importPlan(validatedPlan)
        let paused = try #require(block.allDays[1].sortedExercises.first?.exercise)
        #expect(paused.category == nil)
        #expect(try graph.count(ExerciseCategory.self) == 1)
    }

    @Test("A variation on a new base: the base is created first and the variation points at it")
    func sr_190ec78b_ak_xghk_variationOnNewBase() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.newExercises?[0].oneRepMaxBaseExerciseId = nil
        plan.newExercises?[0].oneRepMaxBaseNewExerciseKey = "ssb"
        plan.newExercises?.append(InterchangePlan.NewExercise(
            key: "ssb", name: "Safety Bar Squat", kind: .mainLift, muscleShares: ["quads": 0.6, "glutes": 0.4]
        ))
        plan.block.startOneRepMaxes?.append(.init(newExerciseKey: "ssb", valueKg: 160))
        let block = try graph.importPlan(try validated(plan, graph: graph))
        let exercises = try graph.context.fetch(FetchDescriptor<Exercise>())
        let ssb = try #require(exercises.first { $0.name == "Safety Bar Squat" })
        let paused = try #require(exercises.first { $0.name == "Paused Squat" })
        #expect(ssb.kind == .mainLift)
        #expect(paused.oneRMBaseExerciseId == ssb.id)
        #expect(ssb.sortOrder < paused.sortOrder)
        #expect(block.plannedOneRepMaxes[ssb.id] == 160)
    }

    @Test("Bodyweight + weight and timed new exercises store their axes explicitly")
    func sr_190ec78b_ak_xghk_newExerciseAxes() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.newExercises?.append(InterchangePlan.NewExercise(
            key: "dips", name: "Ring Dips", kind: .accessory, load: .bodyweightPlus
        ))
        plan.newExercises?.append(InterchangePlan.NewExercise(
            key: "hang", name: "Dead Hang", kind: .accessory, target: .time, load: .bodyweight
        ))
        plan.weeks[0].days[1].exercises?.append(InterchangePlan.Slot(
            newExerciseKey: "dips", sets: [.init(reps: 8, rpe: 8), .init(reps: 8, rpe: 8.5, weight: 5)]
        ))
        plan.weeks[0].days[1].exercises?.append(InterchangePlan.Slot(
            newExerciseKey: "hang", sets: [.init(rpe: 7, durationSeconds: 30)]
        ))
        let block = try graph.importPlan(try validated(plan, graph: graph))
        let slots = block.allDays[1].sortedExercises
        let dips = try #require(slots.first { $0.exercise?.name == "Ring Dips" })
        #expect(dips.exercise?.loadModeRaw == SetLoad.bodyweightPlus.rawValue)
        #expect(dips.exercise?.measurementTargetRaw == nil)
        #expect(dips.resolvedSetPlans.map(\.weight) == [nil, 5])
        let hang = try #require(slots.first { $0.exercise?.name == "Dead Hang" })
        #expect(hang.exercise?.measurementTargetRaw == SetTarget.time.rawValue)
        #expect(hang.exercise?.loadModeRaw == SetLoad.bodyweight.rawValue)
        #expect(hang.resolvedSetPlans.first?.durationSeconds == 30)
        #expect(slots.map(\.sortOrder) == [0, 1, 2, 3])
    }

    // MARK: - Nothing half-done

    @Test("A rejected plan never reaches the importer — nothing is created")
    func sr_190ec78b_ak_xnfq_rejectedCreatesNothing() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.weeks[0].days[0].exercises?[0].sets[0].rpe = 11
        let validation = InterchangePlanValidator.validate(
            plan, library: try graph.library(), now: InterchangePlanValidatorTests.now, calendar: Self.calendar
        )
        #expect(validation.validatedPlan == nil)
        #expect(try graph.count(TrainingBlock.self) == 1)
        #expect(try graph.count(Exercise.self) == 5)
    }

    @Test("An exercise deleted after validation aborts the import and rolls everything back")
    func sr_190ec78b_ak_xnfq_failedImportRollsBack() throws {
        let graph = try makeGraph()
        let plan = try validated(try InterchangePlanValidatorTests.fixture(), graph: graph)
        let lat = try #require(
            try graph.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Lat Pulldown" }
        )
        graph.context.delete(lat)
        try graph.context.save()

        #expect(throws: InterchangePlanImporter.ImportError.self) {
            try graph.importPlan(plan)
        }
        #expect(try graph.count(TrainingBlock.self) == 1)
        #expect(try graph.count(Exercise.self) == 4)
        #expect(try graph.count(TrainingCycle.self) == 0)
        #expect(try graph.count(PlannedExercise.self) == 0)
        #expect(!graph.context.hasChanges)
    }

    @Test("Importing twice creates a second block")
    func sr_190ec78b_ak_xnfq_importTwice() throws {
        let graph = try makeGraph()
        let first = try importFixture(graph)
        // The new exercise now exists, so the same file must reference it by id the second time.
        var plan = try InterchangePlanValidatorTests.fixture()
        let paused = try #require(first.allDays[1].sortedExercises.first?.exercise)
        plan.newExercises = nil
        for week in plan.weeks.indices {
            plan.weeks[week].days[1].exercises?[0].newExerciseKey = nil
            plan.weeks[week].days[1].exercises?[0].exerciseId = paused.id
        }
        let second = try graph.importPlan(try validated(plan, graph: graph))
        #expect(second.id != first.id)
        #expect(second.sortOrder == first.sortOrder + 1)
        #expect(try graph.count(TrainingBlock.self) == 3)
        #expect(try graph.count(Exercise.self) == 6)
    }

    @Test("saveChangesOrThrow persists to the store a fresh context reads")
    func sr_190ec78b_ak_xnfq_saveChangesOrThrowPersists() throws {
        let graph = try makeGraph()
        let context = ModelContext(graph.container)
        context.autosaveEnabled = false
        let block = TrainingBlock()
        block.name = "Saved"
        context.insert(block)
        try context.saveChangesOrThrow()
        #expect(!context.hasChanges)
        let fresh = ModelContext(graph.container)
        let names = try fresh.fetch(FetchDescriptor<TrainingBlock>()).map(\.name)
        #expect(names.sorted() == ["Old", "Saved"])
    }

    // MARK: - Start times (issue #942)

    @Test("Issue #942: a day's startTime becomes the session's start time; a day without one has none")
    func sr_79b11e03_ak_yvfv_blockPlanStartTime() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.weeks[0].days[0].startTime = "18:30"
        plan.weeks[0].days[1].startTime = ""
        let block = try graph.importPlan(try validated(plan, graph: graph))
        let week1 = block.sortedCycles[0].sortedDays
        #expect(week1[0].plannedStartMinute == 1_110)
        #expect(week1[0].date == Self.calendar.startOfDay(for: week1[0].date))
        #expect(week1[1].plannedStartMinute == nil)
        #expect(block.sortedCycles.dropFirst().flatMap(\.days).allSatisfy { $0.plannedStartMinute == nil })
    }

    @Test("Issue #942: a startTime that is no time of day rejects the whole block plan with its path")
    func sr_79b11e03_ak_drgz_blockPlanInvalidStartTime() throws {
        let graph = try makeGraph()
        for text in ["24:00", "7:30", "18:5", "evening", " 18:30"] {
            var plan = try InterchangePlanValidatorTests.fixture()
            plan.weeks[0].days[1].startTime = text
            let validation = InterchangePlanValidator.validate(
                plan, library: try graph.library(), now: InterchangePlanValidatorTests.now, calendar: Self.calendar
            )
            #expect(validation.validatedPlan == nil, "\(text)")
            #expect(
                validation.errors.contains { $0.code == .invalidStartTime && $0.path.hasSuffix("startTime") },
                "\(text)"
            )
        }
    }

    // MARK: - Rides (issue #446)

    /// The fixture plus a Saturday ride in W1 and a ride next to W2's Monday strength day, listed first.
    private static func planWithRides() throws -> InterchangePlan {
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.weeks[0].days.append(InterchangePlanValidatorTests.ride(daysAfterStart: 5, plan: plan))
        plan.weeks[1].days.insert(InterchangePlanValidatorTests.ride(daysAfterStart: 7, plan: plan), at: 0)
        return plan
    }

    @Test("Ride days become cycling days with their segments, ordered after a strength day on the same date")
    func sr_190ec78b_ak_dwcf_rides() throws {
        let graph = try makeGraph()
        let block = try graph.importPlan(try validated(try Self.planWithRides(), graph: graph))
        let cycles = block.sortedCycles

        let week1 = cycles[0].sortedDays
        #expect(week1.map(\.isCycling) == [false, false, true])
        let saturday = week1[2]
        #expect(InterchangePlanValidator.dayLabel(saturday.date, calendar: Self.calendar) == "2026-12-12")
        #expect(saturday.rideName == "Threshold")
        #expect(saturday.rideSegments == InterchangeRidePlan.segments(from: InterchangePlanValidatorTests.threshold))
        #expect(saturday.rideSegments.map(\.mode) == [.free, .erg])
        #expect(saturday.rideSegments[1].cadence == TargetCorridor.Range(88, 95))
        #expect(saturday.exercises.isEmpty)
        #expect(saturday.status == .planned)
        #expect(saturday.iterationIndex == 0)

        // Listed before Monday's strength day in the plan, sorted after it in the block.
        let week2 = cycles[1].sortedDays
        #expect(week2.map(\.isCycling) == [false, true, false])
        #expect(week2.map(\.sortOrder) == [0, 1, 2])
        #expect(week2[0].date == week2[1].date)
        #expect(week2[0].exercises.count == 3)

        // The weekdays stay the strength schedule; rides don't count as strength days.
        #expect(block.defaultTrainingWeekdays == [2, 5])
        #expect(block.allDays.filter(\.isCycling).count == 2)
        #expect(try graph.count(TrainingDay.self) == 8)
    }

    @Test("The summary shows each ride with its segments and counts the rides")
    func sr_258e3d8f_ak_gygd_rideSummary() throws {
        let graph = try makeGraph()
        let validatedPlan = try validated(try Self.planWithRides(), graph: graph)
        let summary = InterchangePlanSummary(validatedPlan, library: try graph.library())
        #expect(summary.dayCount == 8)
        #expect(summary.rideCount == 2)
        #expect(summary.setCount == 43)
        let ride = try #require(summary.weeks[0].days[2].ride)
        #expect(ride.name == "Threshold")
        #expect(ride.segments.count == 2)
        #expect(ride.totalSeconds == 1_080)
        #expect(summary.weeks[0].days[2].exercises.isEmpty)
        #expect(summary.weeks[0].days[0].ride == nil)
        // Listed in the order the import creates the days: strength before a ride on the same date.
        let summaryW2 = summary.weeks[1].days
        #expect(summaryW2.map { $0.ride != nil } == [false, true, false])
    }

    @Test("A library ride stays relative; the plan's new templates join the athlete's library (issue #463)")
    func sr_190ec78b_ak_dwcf_libraryRides() throws {
        let graph = try makeGraph()
        graph.profile.powerProfile = PowerProfile(thresholdWatts: 260)
        try graph.context.save()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.rideTemplates = [InterchangePlanValidatorTests.tempoTemplate]
        plan.weeks[0].days.append(
            InterchangePlanValidatorTests.libraryRide("threshold-3x8", scalePercent: -10, plan: plan)
        )
        var tempo = InterchangePlanValidatorTests.ride(daysAfterStart: 7, plan: plan)
        tempo.cycling = InterchangeCyclingSession(name: "Tempo day", segments: [], templateId: "custom-tempo")
        plan.weeks[1].days.insert(tempo, at: 0)

        let validatedPlan = try validated(plan, graph: graph)
        let summary = InterchangePlanSummary(validatedPlan, library: try graph.library())
        let preview = try #require(summary.weeks[0].days[2].ride)
        #expect(preview.name == "Threshold 3 × 8")
        #expect(preview.totalSeconds == 3_120)
        #expect(preview.segments[1].power == TargetCorridor.Range(220, 235))

        let block = try graph.importPlan(validatedPlan)
        let saturday = try #require(block.sortedCycles[0].sortedDays.last)
        #expect(saturday.isCycling)
        #expect(saturday.rideTemplateId == "threshold-3x8")
        #expect(saturday.ridePlanPercent == -10)
        #expect(saturday.rideName == "Threshold 3 × 8")
        #expect(saturday.rideSegments.isEmpty)
        #expect(saturday.hasRidePlan)

        let fresh = ModelContext(graph.container)
        let profile = try #require(try fresh.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(profile.customRideTemplates == [InterchangePlanValidatorTests.tempoTemplate])
        let tempoDay = try #require(block.sortedCycles[1].sortedDays.first { $0.isCycling })
        #expect(tempoDay.rideName == "Tempo day")
        #expect(tempoDay.ridePlanPercent == nil)
        #expect(tempoDay.rideTemplateId == "custom-tempo")
        #expect(RideLibrary.template(id: "custom-tempo", custom: profile.customRideTemplates)?.name == "Tempo 2 × 15")

        // Exported back as the same library day.
        let exported = try #require(InterchangeRidePlan.plan(of: saturday))
        #expect(exported.templateId == "threshold-3x8")
        #expect(exported.scalePercent == -10)
        #expect(exported.segments.isEmpty)
    }

    @Test("A plan's variant keeps its base in the athlete's library (issue #856)")
    func sr_f622d742_ak_vbbn_planImportKeepsBase() throws {
        let graph = try makeGraph()
        var plan = try InterchangePlanValidatorTests.fixture()
        var variant = InterchangePlanValidatorTests.tempoTemplate
        variant.basedOn = "sweetspot-3x12"
        plan.rideTemplates = [variant]
        _ = try graph.importPlan(try validated(plan, graph: graph))

        let fresh = ModelContext(graph.container)
        let profile = try #require(try fresh.fetch(FetchDescriptor<AthleteProfile>()).first)
        #expect(profile.customRideTemplates.map(\.basedOn) == ["sweetspot-3x12"])
        #expect(RideHistory.lineageRoot(ofId: "custom-tempo", custom: profile.customRideTemplates) == "sweetspot-3x12")
    }

    @Test("A ride's own percentage shows in the preview's watts and lands on the day, never on its week")
    func sr_258e3d8f_ak_gygd_rideOwnScale() throws {
        let graph = try makeGraph()
        graph.profile.powerProfile = PowerProfile(thresholdWatts: 260)
        try graph.context.save()
        var plan = try InterchangePlanValidatorTests.fixture()
        plan.weeks[0].rideScalePercent = 0
        var deload = InterchangePlanValidatorTests.ride(daysAfterStart: 7, plan: plan)
        deload.cycling = InterchangeCyclingSession(name: "", segments: [], templateId: "threshold-3x8", scalePercent: -10)
        plan.weeks[1].days.insert(deload, at: 0)

        let validatedPlan = try validated(plan, graph: graph)
        let summary = InterchangePlanSummary(validatedPlan, library: try graph.library())
        let preview = try #require(summary.weeks[1].days.compactMap(\.ride).first)
        // Same watts as the day's own −10 % in `libraryRides`.
        #expect(preview.segments[1].power == TargetCorridor.Range(220, 235))

        let block = try graph.importPlan(validatedPlan)
        #expect(block.sortedCycles.allSatisfy { $0.rideScalePercent == nil })
        let day = try #require(block.sortedCycles[1].sortedDays.first { $0.isCycling })
        #expect(day.ridePlanPercent == -10)
        #expect(day.effectiveRidePlanPercent == -10)
    }

    // MARK: - Preview

    @Test("The summary counts weeks, days and sets and names the new exercises")
    func sr_258e3d8f_ak_gygd_summary() throws {
        let graph = try makeGraph()
        let validatedPlan = try validated(try InterchangePlanValidatorTests.fixture(), graph: graph)
        let summary = InterchangePlanSummary(validatedPlan, library: try graph.library())
        #expect(summary.blockName == "Winter strength")
        #expect(summary.weekCount == 3)
        #expect(summary.dayCount == 6)
        #expect(summary.setCount == 43)
        #expect(summary.newExercises.map(\.name) == ["Paused Squat"])
        #expect(summary.newExercises.first?.baseName == "Squat")
        #expect(summary.startOneRepMaxes.map(\.name) == ["Squat"])
        #expect(summary.startOneRepMaxes.first?.valueKg == 182.5)
        #expect(summary.warnings.isEmpty)
        let squat = try #require(summary.weeks.first?.days.first?.exercises.first)
        #expect(squat.setGroups.map(\.count) == [1, 3])
        #expect(squat.plansAgainstOneRepMax)
        #expect(summary.weeks[0].days[1].exercises.first?.isNew == true)
    }
}

// MARK: - Replacing a block (issue #720)

extension InterchangePlanImporterTests {

    /// The fixture again, for a second pass after it was imported: its new exercise exists now, so
    /// the plan references it by id instead of declaring it.
    private func revisedFixture(_ graph: Graph, replacing blockID: UUID?) throws -> InterchangePlan {
        var plan = try InterchangePlanValidatorTests.fixture()
        let paused = try #require(
            try graph.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Paused Squat" }
        )
        plan.newExercises = nil
        for week in plan.weeks.indices {
            for day in plan.weeks[week].days.indices {
                guard let slots = plan.weeks[week].days[day].exercises else { continue }
                plan.weeks[week].days[day].exercises = slots.map { slot in
                    var slot = slot
                    if slot.newExerciseKey == "paused-squat" {
                        slot.newExerciseKey = nil
                        slot.exerciseId = paused.id
                    }
                    return slot
                }
            }
        }
        plan.replacesBlockId = blockID
        return plan
    }

    @Test("Issue #720: the same plan again shows no differences to the block it replaces")
    func sr_5be73f5b_ak_txrk_replacementWithoutChanges() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        let plan = try revisedFixture(graph, replacing: block.id)
        let library = try graph.library()
        #expect(library.existingBlocks.first { $0.id == block.id }?.replaceability == .replaceable)
        let summary = InterchangePlanSummary(try validated(plan, graph: graph), library: library, calendar: Self.calendar)
        #expect(summary.replacement?.blockId == block.id)
        let diff = try #require(summary.replacementDiff)
        #expect(!diff.hasChanges, "\(diff)")
    }

    @Test("Issue #942: a replacement that only adds a start time shows it in the preview and imports it")
    func sr_79b11e03_ak_yvfv_replacementShowsStartTime() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        var plan = try revisedFixture(graph, replacing: block.id)
        plan.weeks[0].days[0].startTime = "18:30"
        let library = try graph.library()
        let summary = InterchangePlanSummary(try validated(plan, graph: graph), library: library, calendar: Self.calendar)
        #expect(summary.weeks[0].days[0].startMinute == 1_110)
        let diff = try #require(summary.replacementDiff)
        #expect(diff.hasChanges)
        let changed = diff.weeks.flatMap(\.days).filter(\.startChanged)
        #expect(changed.count == 1)
        #expect(changed.first?.newStartMinute == 1_110)
        #expect(changed.first?.change == .changed)

        let replaced = try graph.importPlan(try validated(plan, graph: graph))
        #expect(replaced.sortedCycles[0].sortedDays[0].plannedStartMinute == 1_110)
    }

    @Test("Issue #720: a plan replaces an unstarted block in place, keeping its id, state and calendar entries")
    func sr_5be73f5b_ak_txrk_replacesBlock() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        let blockID = block.id
        let sortOrder = block.sortOrder
        let oldDayIDs = Set(block.allDays.map(\.id))
        block.allDays[1].calendarEventIdentifier = "event-kept"   // 2026-12-10
        block.allDays[5].calendarEventIdentifier = "event-gone"   // 2026-12-24
        block.returnToDraft()
        try graph.context.save()

        var plan = try revisedFixture(graph, replacing: blockID)
        plan.block.name = "Winter strength v2"
        plan.weeks[2].days.removeLast()
        plan.weeks[0].days[0].exercises?[0].sets[0].rpe = 8.5
        let validatedPlan = try validated(plan, graph: graph)
        let summary = InterchangePlanSummary(validatedPlan, library: try graph.library(), calendar: Self.calendar)
        let diff = try #require(summary.replacementDiff)
        #expect(diff.weeks.map(\.change) == [.changed, .unchanged, .changed])
        #expect(diff.weeks[2].changedDays.map(\.change) == [.removed])

        let replaced = try InterchangePlanImporter.replaceBlock(
            blockID, with: validatedPlan, profileID: graph.profile.id, container: graph.container,
            calendar: Self.calendar
        )
        #expect(replaced.blockID == blockID)
        #expect(replaced.removedCalendarEvents == ["event-gone"])

        let updated = try graph.block(blockID)
        #expect(updated.name == "Winter strength v2")
        #expect(updated.sortOrder == sortOrder)
        #expect(!updated.isPlanningFinished)
        #expect(updated.sortedCycles.map(\.name) == ["W1", "W2", "Deload"])
        #expect(updated.allDays.count == 5)
        #expect(Set(updated.allDays.map(\.id)).isDisjoint(with: oldDayIDs))
        #expect(updated.allDays[1].calendarEventIdentifier == "event-kept")
        #expect(updated.allDays[0].sortedExercises.first?.resolvedSetPlans.first?.rpe == 8.5)
        #expect(updated.plannedOneRepMaxes[graph.squat.id] == 182.5)
        #expect(try graph.count(TrainingBlock.self) == 2)
        #expect(try graph.count(TrainingCycle.self) == 3)
        #expect(try graph.count(TrainingDay.self) == 5)
        #expect(try graph.count(Exercise.self) == 6)
    }

    @Test("Issue #720: a block with a running session or a skipped day isn't replaced")
    func sr_5be73f5b_ak_yx7g_refusesStartedBlock() throws {
        let graph = try makeGraph()
        let block = try importFixture(graph)
        let plan = try revisedFixture(graph, replacing: block.id)
        let validatedPlan = try validated(plan, graph: graph)
        let name = block.name

        #expect(throws: InterchangePlanImporter.ImportError.blockStarted(name)) {
            try InterchangePlanImporter.replaceBlock(
                block.id, with: validatedPlan, profileID: graph.profile.id,
                sessionDayIDs: [nil, block.allDays[0].id], container: graph.container, calendar: Self.calendar
            )
        }

        block.allDays[2].status = .skipped
        try graph.context.save()
        #expect(block.planReplaceability == .started)
        #expect(throws: InterchangePlanImporter.ImportError.blockStarted(name)) {
            try InterchangePlanImporter.replaceBlock(
                block.id, with: validatedPlan, profileID: graph.profile.id, container: graph.container,
                calendar: Self.calendar
            )
        }
        #expect(try graph.count(TrainingDay.self) == 6)
        let validation = InterchangePlanValidator.validate(
            plan, library: try graph.library(), now: InterchangePlanValidatorTests.now, calendar: Self.calendar
        )
        #expect(validation.errors.map(\.code) == [.replaceBlockStarted])
    }

    @Test("Issue #1117: lighter rows without RPE keep their kg, tire nothing, and aren't the base row")
    func sr_e849ed8e_ak_wsqs_lighterRowsBeforeTheWorkSets() throws {
        let graph = try makeGraph()
        let plan = try InterchangePlanLighterSetTests.withRows()
        let block = try graph.importPlan(try validated(plan, graph: graph))
        let squat = try #require(block.allDays[0].sortedExercises.first { $0.exercise?.id == graph.squat.id })
        let rows = squat.resolvedSetPlans
        let firstWork = try #require(plan.weeks[0].days[0].exercises?[0].sets[2])
        #expect(rows.prefix(2).map(\.rpe) == [0, 0])
        #expect(rows.prefix(2).map(\.weight) == [60, 100])
        #expect(rows[2].rpe == firstWork.rpe)
        #expect(rows[2].weight == nil)
        // The base (what a row added in the gym copies) is the first work set, not the ramp-up.
        #expect(squat.targetRPE == firstWork.rpe)
        #expect(squat.plannedReps == firstWork.reps)
        #expect(squat.plannedWeightManual == nil)
        // The lighter rows don't count among the sets before the work sets.
        #expect(SetPosition.priorSets(beforeRow: 2, of: squat) == 0)
        #expect(SetPosition.priorSets(beforeRow: 3, of: squat) == 1)
    }
}
