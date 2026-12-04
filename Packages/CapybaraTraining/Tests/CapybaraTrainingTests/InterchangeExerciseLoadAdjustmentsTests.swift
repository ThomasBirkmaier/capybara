import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #862: a plan's `exerciseAdjustments` may also set an exercise's systemic load and muscle
/// shares, and `newExercises` its systemic load. The rules on their own, then a block plan and a
/// week plan carrying them, validated and applied against a real store (same week as
/// `InterchangeWeekPlanTests`: Monday 2026-11-23, +01:00).
@Suite("Exercise adjustments: systemic load and muscle shares")
@MainActor
struct InterchangeExerciseLoadAdjustmentsTests {

    private static var calendar: Calendar { InterchangeWeekPlanTests.calendar }
    private static func date(_ day: Int, hour: Int = 0) -> Date { InterchangeWeekPlanTests.date(day, hour: hour) }

    // MARK: - Rules

    private static let benchID = UUID()
    private static let pinID = UUID()
    private static let flyID = UUID()
    private static let stretchID = UUID()
    private static let benchShares = ["chest": 0.6, "triceps": 0.25, "shoulders": 0.15]

    private static let infos: [InterchangePlanLibrary.ExerciseInfo] = [
        .init(
            id: benchID, name: "Bench Press", kind: .mainLift, target: .reps, load: .loaded,
            muscleShares: benchShares, systemicLoad: 0.6
        ),
        .init(
            id: pinID, name: "Pin Bench", kind: .variation, target: .reps, load: .loaded,
            oneRepMaxBaseExerciseId: benchID, oneRepMaxFactor: 0.85, systemicLoad: 0.6
        ),
        .init(id: flyID, name: "Cable Fly", kind: .accessory, target: .reps, load: .loaded, systemicLoad: 0.05),
        .init(id: stretchID, name: "Pec Stretch", kind: .stretch, target: .time, load: .bodyweight)
    ]

    private static func adjust(
        _ id: UUID, factor: Double? = nil, load: Double? = nil, shares: [String: Double]? = nil,
        reason: String = "Logged sets"
    ) -> InterchangePlan.ExerciseAdjustment {
        InterchangePlan.ExerciseAdjustment(
            exerciseId: id, oneRepMaxFactor: factor, systemicLoad: load, muscleShares: shares, reason: reason
        )
    }

    @Test("A load or shares entry yields old and new values with the trimmed reason")
    func sr_1bffe551_ak_bbc3_validEntry() {
        let shares = ["chest": 0.5, "triceps": 0.3, "shoulders": 0.2]
        let outcome = InterchangeExerciseAdjustments.check(
            [Self.adjust(Self.benchID, load: 0.7, shares: shares, reason: "  Squat sets heavier after bench  ")],
            exercises: Self.infos
        )
        #expect(outcome.errors.isEmpty)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.changes == [InterchangeFactorChange(
            exerciseId: Self.benchID, name: "Bench Press", baseName: nil, oldFactor: nil, newFactor: nil,
            oldSystemicLoad: 0.6, newSystemicLoad: 0.7, oldMuscleShares: Self.benchShares,
            newMuscleShares: shares, reason: "Squat sets heavier after bench"
        )])
        // A variation without an own value shows the inherited one as old.
        let pin = InterchangeExerciseAdjustments.check([Self.adjust(Self.pinID, load: 0.5)], exercises: Self.infos)
        #expect(pin.changes.first?.oldSystemicLoad == 0.6)
        #expect(pin.changes.first?.newFactor == nil)
    }

    @Test("Empty entries, loads out of range or on movement work, and bad shares are errors")
    func sr_1bffe551_ak_bbc3_errors() {
        func codes(_ adjustment: InterchangePlan.ExerciseAdjustment) -> [InterchangePlanIssue.Code] {
            let outcome = InterchangeExerciseAdjustments.check([adjustment], exercises: Self.infos)
            if !outcome.errors.isEmpty { #expect(outcome.changes.isEmpty) }
            return outcome.errors.map(\.code)
        }
        #expect(codes(Self.adjust(Self.benchID)) == [.adjustmentEmpty])
        #expect(codes(Self.adjust(Self.benchID, load: 0.04)) == [.invalidSystemicLoad])
        #expect(codes(Self.adjust(Self.benchID, load: 1.01)) == [.invalidSystemicLoad])
        #expect(codes(Self.adjust(Self.benchID, load: .nan)) == [.invalidSystemicLoad])
        #expect(codes(Self.adjust(Self.stretchID, load: 0.1)) == [.invalidSystemicLoad])
        #expect(codes(Self.adjust(Self.flyID, shares: [:])) == [.invalidMuscleShares])
        #expect(codes(Self.adjust(Self.flyID, shares: ["chest": 0.5])) == [.invalidMuscleShares])
        #expect(codes(Self.adjust(Self.flyID, shares: ["pecs": 1])) == [.invalidMuscleShares])
        // The factor keeps its own rule when it comes with a load.
        #expect(codes(Self.adjust(Self.flyID, factor: 0.9, load: 0.1)) == [.adjustmentNotVariation])
        #expect(codes(Self.adjust(Self.benchID, load: 0.7, reason: " ")) == [.adjustmentReasonMissing])
        // The edges of the range are fine.
        #expect(codes(Self.adjust(Self.flyID, load: 0.05)).isEmpty)
        #expect(codes(Self.adjust(Self.benchID, load: 1.0)).isEmpty)
    }

    @Test("A load moved by more than 0.3 or a value left as it is only warns")
    func sr_1bffe551_ak_bbc3_warnings() {
        func codes(_ adjustment: InterchangePlan.ExerciseAdjustment) -> [InterchangePlanIssue.Code] {
            let outcome = InterchangeExerciseAdjustments.check([adjustment], exercises: Self.infos)
            #expect(outcome.errors.isEmpty)
            #expect(outcome.changes.count == 1)
            return outcome.warnings.map(\.code)
        }
        #expect(codes(Self.adjust(Self.benchID, load: 0.95)) == [.adjustmentLargeChange])
        #expect(codes(Self.adjust(Self.benchID, load: 0.25)) == [.adjustmentLargeChange])
        #expect(codes(Self.adjust(Self.benchID, load: 0.9)).isEmpty)
        #expect(codes(Self.adjust(Self.benchID, load: 0.6)) == [.adjustmentUnchanged])
        #expect(codes(Self.adjust(Self.benchID, shares: Self.benchShares)) == [.adjustmentUnchanged])
        #expect(codes(Self.adjust(Self.benchID, shares: ["chest": 0.7, "triceps": 0.3])).isEmpty)
    }

    // MARK: - Store fixture

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        let week: TrainingCycle
        let bench: Exercise
        let pin: Exercise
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

        func weekState() throws -> InterchangeWeekPlanState {
            InterchangeWeekPlanImporter.state(
                blocks: try context.fetch(FetchDescriptor<TrainingBlock>()), profileID: profile.id,
                exercises: try context.fetch(FetchDescriptor<Exercise>())
            )
        }

        /// The exercise as a fresh context reads it from the store.
        func fresh(_ exercise: Exercise) throws -> Exercise {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Exercise>()).first { $0.id == exercise.id })
        }

        func fresh(named name: String) throws -> Exercise {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Exercise>()).first { $0.name == name })
        }
    }

    private func makeGraph() throws -> Graph {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)

        let bench = Exercise()
        bench.name = "Bench Press"
        bench.kind = .mainLift
        bench.strainFactor = 0.6
        bench.muscleSharesBySlug = Self.benchShares
        bench.profile = profile
        context.insert(bench)
        let pin = Exercise()
        pin.name = "Pin Bench"
        pin.kind = .variation
        pin.oneRMBaseExerciseId = bench.id
        pin.oneRMFactor = 0.85
        pin.sortOrder = 1
        pin.profile = profile
        context.insert(pin)

        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = Date(timeIntervalSince1970: 1_790_000_000)
        snapshot.oneRepMaxes = [bench.id: 120]
        snapshot.profile = profile
        context.insert(snapshot)

        let block = TrainingBlock()
        block.name = "Hypertrophy"
        block.startDate = Self.date(0)
        block.profile = profile
        context.insert(block)
        let week = TrainingCycle()
        week.name = "W1"
        week.block = block
        context.insert(week)
        let monday = TrainingDay()
        monday.date = Self.date(0, hour: 18)
        monday.cycle = week
        context.insert(monday)
        context.saveChanges()
        return Graph(container: container, profile: profile, block: block, week: week, bench: bench, pin: pin)
    }

    /// One Monday a week after the fixture's, planning bench press and the new exercises' first,
    /// plus the given adjustments.
    private func blockPlan(
        _ graph: Graph, newExercises: [InterchangePlan.NewExercise]? = nil,
        adjustments: [InterchangePlan.ExerciseAdjustment]?
    ) -> InterchangePlan {
        let set = InterchangePlan.PlannedSet(reps: 5, rpe: 8, weight: nil, durationSeconds: nil, isAMRAP: nil)
        let accessorySet = InterchangePlan.PlannedSet(reps: 12, rpe: 8, weight: 20, durationSeconds: nil, isAMRAP: nil)
        var slots = [InterchangePlan.Slot(exerciseId: graph.bench.id, newExerciseKey: nil, note: nil, sets: [set])]
        slots += (newExercises ?? []).map {
            InterchangePlan.Slot(exerciseId: nil, newExerciseKey: $0.key, note: nil, sets: [accessorySet])
        }
        let day = InterchangePlan.Day(date: Self.date(7), note: nil, sessionType: nil, exercises: slots, cycling: nil)
        return InterchangePlan(
            format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
            createdAt: nil, createdBy: "Claude", basedOnExportAt: nil, athleteId: nil,
            block: InterchangePlan.Block(name: "Strength", note: nil, trainingWeekdays: [2], startOneRepMaxes: nil),
            newExercises: newExercises, rideTemplates: nil,
            weeks: [InterchangePlan.Week(name: "W1", days: [day], rideScalePercent: nil, deload: nil)],
            exerciseAdjustments: adjustments
        )
    }

    private func validateBlock(_ plan: InterchangePlan, graph: Graph) throws -> InterchangePlanValidation {
        InterchangePlanValidator.validate(plan, library: try graph.library(), now: Self.date(0), calendar: Self.calendar)
    }

    private func importBlock(_ validated: InterchangeValidatedPlan, graph: Graph) throws {
        _ = try InterchangePlanImporter.importPlan(
            validated, profileID: graph.profile.id, container: graph.container, calendar: Self.calendar
        )
    }

    // MARK: - Applying

    @Test("A block plan writes the load and the shares; the factor stays")
    func sr_1bffe551_ak_wp5d_blockPlanWrites() throws {
        let graph = try makeGraph()
        let shares = ["chest": 0.5, "triceps": 0.3, "shoulders": 0.2]
        let plan = blockPlan(graph, adjustments: [
            Self.adjust(graph.bench.id, load: 0.7, shares: shares),
            Self.adjust(graph.pin.id, load: 0.55)
        ])
        let validation = try validateBlock(plan, graph: graph)
        #expect(validation.errors.isEmpty)
        let validated = try #require(validation.validatedPlan)
        #expect(validated.factorChanges.map(\.newSystemicLoad) == [0.7, 0.55])
        try importBlock(validated, graph: graph)

        let bench = try graph.fresh(graph.bench)
        #expect(bench.strainFactor == 0.7)
        #expect(bench.muscleSharesBySlug == shares)
        let pin = try graph.fresh(graph.pin)
        #expect(pin.strainFactor == 0.55)
        #expect(pin.oneRMFactor == 0.85)
        #expect(pin.muscleSharesBySlug.isEmpty)
        // The exercise the main context held before the import shows it too (issue #692).
        #expect(graph.bench.strainFactor == 0.7)
    }

    @Test("A week plan with only a shares entry writes the shares")
    func sr_1bffe551_ak_wp5d_weekPlanWrites() throws {
        let graph = try makeGraph()
        let shares = ["chest": 0.7, "triceps": 0.3]
        let plan = InterchangeWeekPlan(
            format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
            kind: InterchangeWeekPlan.kind, createdAt: nil, createdBy: "Claude", basedOnExportAt: nil,
            blockId: graph.block.id, weekId: graph.week.id, note: nil, days: [],
            exerciseAdjustments: [Self.adjust(graph.pin.id, shares: shares)]
        )
        let validation = InterchangeWeekPlanValidator.validate(
            plan, state: try graph.weekState(), now: Self.date(0), calendar: Self.calendar
        )
        guard case .valid(let validated) = validation else {
            Issue.record("Expected a valid week plan, got \(validation)")
            return
        }
        _ = try InterchangeWeekPlanImporter.apply(
            validated, profileID: graph.profile.id, container: graph.container, now: Self.date(0), calendar: Self.calendar
        )
        let pin = try graph.fresh(graph.pin)
        #expect(pin.muscleSharesBySlug == shares)
        #expect(pin.strainFactor == nil)
        #expect(pin.oneRMFactor == 0.85)
    }

    @Test("A load or shares edited in the app after the preview is never overwritten")
    func sr_1bffe551_ak_sh8n_laterEditKept() throws {
        let graph = try makeGraph()
        let loadPlan = try #require(
            try validateBlock(blockPlan(graph, adjustments: [Self.adjust(graph.bench.id, load: 0.7)]), graph: graph)
                .validatedPlan
        )
        let sharesPlan = try #require(
            try validateBlock(
                blockPlan(graph, adjustments: [Self.adjust(graph.bench.id, shares: ["chest": 1])]), graph: graph
            ).validatedPlan
        )
        graph.bench.strainFactor = 0.5
        graph.context.saveChanges()
        #expect(throws: InterchangePlanImporter.ImportError.adjustmentNoLongerFits("Bench Press")) {
            try importBlock(loadPlan, graph: graph)
        }
        #expect(try graph.fresh(graph.bench).strainFactor == 0.5)

        graph.bench.muscleSharesBySlug = ["chest": 0.8, "triceps": 0.2]
        graph.context.saveChanges()
        #expect(throws: InterchangePlanImporter.ImportError.adjustmentNoLongerFits("Bench Press")) {
            try importBlock(sharesPlan, graph: graph)
        }
        #expect(try graph.fresh(graph.bench).muscleSharesBySlug == ["chest": 0.8, "triceps": 0.2])
        // Neither attempt left a block behind.
        #expect(try graph.context.fetchCount(FetchDescriptor<TrainingBlock>()) == 1)
    }

    @Test("A week plan never overwrites a load edited in the app after the preview")
    func sr_1bffe551_ak_sh8n_weekPlanKeepsLaterEdit() throws {
        let graph = try makeGraph()
        let plan = InterchangeWeekPlan(
            format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
            kind: InterchangeWeekPlan.kind, createdAt: nil, createdBy: "Claude", basedOnExportAt: nil,
            blockId: graph.block.id, weekId: graph.week.id, note: nil, days: [],
            exerciseAdjustments: [Self.adjust(graph.bench.id, load: 0.7)]
        )
        let validation = InterchangeWeekPlanValidator.validate(
            plan, state: try graph.weekState(), now: Self.date(0), calendar: Self.calendar
        )
        guard case .valid(let validated) = validation else {
            Issue.record("Expected a valid week plan, got \(validation)")
            return
        }
        graph.bench.strainFactor = 0.5
        graph.context.saveChanges()
        #expect(throws: InterchangeWeekPlanImporter.ImportError.self) {
            try InterchangeWeekPlanImporter.apply(
                validated, profileID: graph.profile.id, container: graph.container, now: Self.date(0),
                calendar: Self.calendar
            )
        }
        #expect(try graph.fresh(graph.bench).strainFactor == 0.5)
    }

    @Test("A variation whose base's load changed after the preview keeps its inherited load")
    func sr_1bffe551_ak_sh8n_inheritedLoadRechecked() throws {
        let graph = try makeGraph()
        let validated = try #require(
            try validateBlock(blockPlan(graph, adjustments: [Self.adjust(graph.pin.id, load: 0.55)]), graph: graph)
                .validatedPlan
        )
        graph.bench.strainFactor = 0.65
        graph.context.saveChanges()
        #expect(throws: InterchangePlanImporter.ImportError.adjustmentNoLongerFits("Pin Bench")) {
            try importBlock(validated, graph: graph)
        }
        #expect(try graph.fresh(graph.pin).strainFactor == nil)
    }

    // MARK: - New exercises

    @Test("A new exercise keeps its load, without one it inherits; bad loads are errors")
    func sr_1bffe551_ak_gt6t_newExerciseLoad() throws {
        let graph = try makeGraph()
        let fly = InterchangePlan.NewExercise(
            key: "fly", name: "Low Cable Fly", kind: .accessory, muscleShares: ["chest": 1], systemicLoad: 0.1
        )
        let raise = InterchangePlan.NewExercise(
            key: "raise", name: "Lean-Away Raise", kind: .accessory, muscleShares: ["shoulders": 1]
        )
        let validation = try validateBlock(blockPlan(graph, newExercises: [fly, raise], adjustments: nil), graph: graph)
        #expect(validation.errors.isEmpty)
        try importBlock(try #require(validation.validatedPlan), graph: graph)
        #expect(try graph.fresh(named: "Low Cable Fly").strainFactor == 0.1)
        #expect(try graph.fresh(named: "Lean-Away Raise").strainFactor == nil)

        func codes(_ exercise: InterchangePlan.NewExercise) throws -> [InterchangePlanIssue.Code] {
            try validateBlock(blockPlan(graph, newExercises: [exercise], adjustments: nil), graph: graph)
                .errors.map(\.code)
        }
        var heavy = fly
        heavy.name = "Heavy Fly"
        heavy.systemicLoad = 1.2
        #expect(try codes(heavy) == [.invalidSystemicLoad])
        let mobility = InterchangePlan.NewExercise(
            key: "hips", name: "Hip Circles", kind: .mobility, systemicLoad: 0.1
        )
        #expect(try codes(mobility).contains(.invalidSystemicLoad))
    }
}
