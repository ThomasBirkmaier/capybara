import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #603: a plan's `exerciseAdjustments` — new 1RM factors for existing variations. The rules
/// on their own, then a block plan and a week plan carrying them, validated and applied against a
/// real store (same week as `InterchangeWeekPlanTests`: Monday 2026-11-23, +01:00).
@Suite("InterchangeExerciseAdjustments")
@MainActor
struct InterchangeExerciseAdjustmentsTests {

    private static var calendar: Calendar { InterchangeWeekPlanTests.calendar }
    private static func date(_ day: Int, hour: Int = 0) -> Date { InterchangeWeekPlanTests.date(day, hour: hour) }

    // MARK: - Rules

    private static let benchID = UUID()
    private static let pinID = UUID()
    private static let rowID = UUID()

    private static let infos: [InterchangePlanLibrary.ExerciseInfo] = [
        .init(id: benchID, name: "Bench Press", kind: .mainLift, target: .reps, load: .loaded),
        .init(
            id: pinID, name: "Pin Bench", kind: .variation, target: .reps, load: .loaded,
            oneRepMaxBaseExerciseId: benchID, oneRepMaxFactor: 0.85
        ),
        .init(id: rowID, name: "Barbell Row", kind: .accessory, target: .reps, load: .loaded)
    ]

    private static func adjust(_ id: UUID, _ factor: Double, reason: String = "Logged sets") -> InterchangePlan.ExerciseAdjustment {
        InterchangePlan.ExerciseAdjustment(exerciseId: id, oneRepMaxFactor: factor, reason: reason)
    }

    @Test("A valid entry yields the change old → new with the base lift and the trimmed reason")
    func sr_16ebe5d9_ak_d08b_validEntry() {
        let outcome = InterchangeExerciseAdjustments.check(
            [Self.adjust(Self.pinID, 0.92, reason: "  5 sets at RPE 8 over 3 weeks  ")], exercises: Self.infos
        )
        #expect(outcome.errors.isEmpty)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.changes == [InterchangeFactorChange(
            exerciseId: Self.pinID, name: "Pin Bench", baseName: "Bench Press",
            oldFactor: 0.85, newFactor: 0.92, reason: "5 sets at RPE 8 over 3 weeks"
        )])
    }

    @Test("Unknown, non-variation, out-of-range, reasonless and duplicate entries are errors")
    func sr_16ebe5d9_ak_d08b_errors() {
        func codes(_ adjustments: [InterchangePlan.ExerciseAdjustment]) -> [InterchangePlanIssue.Code] {
            InterchangeExerciseAdjustments.check(adjustments, exercises: Self.infos).errors.map(\.code)
        }
        #expect(codes([Self.adjust(UUID(), 0.9)]) == [.unknownExercise])
        #expect(codes([Self.adjust(Self.benchID, 0.9)]) == [.adjustmentNotVariation])
        #expect(codes([Self.adjust(Self.rowID, 0.9)]) == [.adjustmentNotVariation])
        // A variation without a base lift has no factor to adjust either.
        let orphan = InterchangePlanLibrary.ExerciseInfo(
            id: UUID(), name: "Orphan Press", kind: .variation, target: .reps, load: .loaded
        )
        let orphaned = InterchangeExerciseAdjustments.check(
            [Self.adjust(orphan.id, 0.9)], exercises: Self.infos + [orphan]
        )
        #expect(orphaned.errors.map(\.code) == [.adjustmentNotVariation])
        #expect(codes([Self.adjust(Self.pinID, 1.6)]) == [.invalidVariationFactor])
        #expect(codes([Self.adjust(Self.pinID, 0.2)]) == [.invalidVariationFactor])
        #expect(codes([Self.adjust(Self.pinID, .nan)]) == [.invalidVariationFactor])
        #expect(codes([Self.adjust(Self.pinID, 0.9, reason: "  ")]) == [.adjustmentReasonMissing])
        #expect(codes([Self.adjust(Self.pinID, 0.9), Self.adjust(Self.pinID, 0.95)]) == [.duplicateAdjustment])
        let rejected = InterchangeExerciseAdjustments.check([Self.adjust(Self.benchID, 0.9)], exercises: Self.infos)
        #expect(rejected.changes.isEmpty)
        #expect(rejected.errors.first?.path == "exerciseAdjustments[0] › Bench Press")
    }

    @Test("A change by more than 0.15 or no change at all only warns")
    func sr_16ebe5d9_ak_d08b_warnings() {
        func codes(_ factor: Double) -> [InterchangePlanIssue.Code] {
            let outcome = InterchangeExerciseAdjustments.check([Self.adjust(Self.pinID, factor)], exercises: Self.infos)
            #expect(outcome.errors.isEmpty)
            #expect(outcome.changes.count == 1)
            return outcome.warnings.map(\.code)
        }
        #expect(codes(1.01) == [.adjustmentLargeChange])
        #expect(codes(0.69) == [.adjustmentLargeChange])
        #expect(codes(1.0).isEmpty)
        #expect(codes(0.85) == [.adjustmentUnchanged])
    }

    // MARK: - Store fixture

    private struct Graph {
        let container: ModelContainer
        let profile: AthleteProfile
        let block: TrainingBlock
        let week: TrainingCycle
        let monday: TrainingDay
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

        func freshPin() throws -> Exercise {
            try #require(try ModelContext(container).fetch(FetchDescriptor<Exercise>()).first { $0.id == pin.id })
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
        return Graph(
            container: container, profile: profile, block: block, week: week, monday: monday, bench: bench, pin: pin
        )
    }

    // MARK: - Block plan

    /// One Monday a week after the fixture's, planning bench press, plus the given adjustments.
    private func blockPlan(_ graph: Graph, adjustments: [InterchangePlan.ExerciseAdjustment]?) -> InterchangePlan {
        let set = InterchangePlan.PlannedSet(reps: 5, rpe: 8, weight: nil, durationSeconds: nil, isAMRAP: nil)
        let day = InterchangePlan.Day(
            date: Self.date(7), note: nil, sessionType: nil,
            exercises: [InterchangePlan.Slot(exerciseId: graph.bench.id, newExerciseKey: nil, note: nil, sets: [set])],
            cycling: nil
        )
        return InterchangePlan(
            format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
            createdAt: nil, createdBy: "Claude", basedOnExportAt: nil, athleteId: nil,
            block: InterchangePlan.Block(name: "Strength", note: nil, trainingWeekdays: [2], startOneRepMaxes: nil),
            newExercises: nil, rideTemplates: nil,
            weeks: [InterchangePlan.Week(name: "W1", days: [day], rideScalePercent: nil, deload: nil)],
            exerciseAdjustments: adjustments
        )
    }

    private func validateBlock(_ plan: InterchangePlan, graph: Graph) throws -> InterchangePlanValidation {
        InterchangePlanValidator.validate(plan, library: try graph.library(), now: Self.date(0), calendar: Self.calendar)
    }

    @Test("A block plan carries the change into the summary and writes the factor with the block")
    func sr_16ebe5d9_ak_c54w_blockPlanApplies() throws {
        let graph = try makeGraph()
        let plan = blockPlan(graph, adjustments: [Self.adjust(graph.pin.id, 0.92)])
        let validation = try validateBlock(plan, graph: graph)
        #expect(validation.errors.isEmpty)
        let validated = try #require(validation.validatedPlan)
        #expect(validated.factorChanges.map(\.newFactor) == [0.92])
        let summary = InterchangePlanSummary(validated, library: try graph.library(), calendar: Self.calendar)
        #expect(summary.factorChanges.first?.oldFactor == 0.85)

        _ = try InterchangePlanImporter.importPlan(
            validated, profileID: graph.profile.id, container: graph.container, calendar: Self.calendar
        )
        #expect(try graph.freshPin().oneRMFactor == 0.92)
        // Issue #692: the exercise the main context held before the import shows it too.
        #expect(graph.pin.oneRMFactor == 0.92)
    }

    @Test("An invalid adjustment rejects the whole block plan")
    func sr_16ebe5d9_ak_c54w_blockPlanRejects() throws {
        let graph = try makeGraph()
        let plan = blockPlan(graph, adjustments: [Self.adjust(graph.bench.id, 0.92)])
        #expect(try validateBlock(plan, graph: graph).errors.map(\.code) == [.adjustmentNotVariation])
    }

    @Test("A block plan whose variation lost its base by import time writes nothing")
    func sr_16ebe5d9_ak_zdxv_blockImportRechecks() throws {
        let graph = try makeGraph()
        let validated = try #require(
            try validateBlock(blockPlan(graph, adjustments: [Self.adjust(graph.pin.id, 0.92)]), graph: graph)
                .validatedPlan
        )
        graph.pin.oneRMBaseExerciseId = nil
        graph.context.saveChanges()
        #expect(throws: InterchangePlanImporter.ImportError.adjustmentNoLongerFits("Pin Bench")) {
            try InterchangePlanImporter.importPlan(
                validated, profileID: graph.profile.id, container: graph.container, calendar: Self.calendar
            )
        }
        #expect(try graph.context.fetchCount(FetchDescriptor<TrainingBlock>()) == 1)
        #expect(try graph.freshPin().oneRMFactor == 0.85)
    }

    @Test("A factor edited in the app after the preview is never overwritten")
    func sr_16ebe5d9_ak_zdxv_blockImportKeepsLaterEdit() throws {
        let graph = try makeGraph()
        let validated = try #require(
            try validateBlock(blockPlan(graph, adjustments: [Self.adjust(graph.pin.id, 0.92)]), graph: graph)
                .validatedPlan
        )
        graph.pin.oneRMFactor = 0.88
        graph.context.saveChanges()
        #expect(throws: InterchangePlanImporter.ImportError.adjustmentNoLongerFits("Pin Bench")) {
            try InterchangePlanImporter.importPlan(
                validated, profileID: graph.profile.id, container: graph.container, calendar: Self.calendar
            )
        }
        #expect(try graph.freshPin().oneRMFactor == 0.88)
    }

    @Test("A plan file without exerciseAdjustments still decodes and changes no factor")
    func sr_16ebe5d9_ak_c54w_oldFilesStillValid() throws {
        let graph = try makeGraph()
        let data = try InterchangePlanDecoder.encode(blockPlan(graph, adjustments: nil), timeZone: Self.calendar.timeZone)
        #expect(!String(decoding: data, as: UTF8.self).contains("exerciseAdjustments"))
        let validation = InterchangePlanValidator.validate(
            data: data, library: try graph.library(), now: Self.date(0), calendar: Self.calendar
        )
        #expect(validation.validatedPlan?.factorChanges == [])
    }

    // MARK: - Week plan

    private func weekPlan(
        _ graph: Graph, days: [InterchangeWeekPlan.Day] = [], adjustments: [InterchangePlan.ExerciseAdjustment]?
    ) -> InterchangeWeekPlan {
        InterchangeWeekPlan(
            format: InterchangePlan.formatIdentifier, formatVersion: InterchangePlan.currentFormatVersion,
            kind: InterchangeWeekPlan.kind, createdAt: nil, createdBy: "Claude", basedOnExportAt: nil,
            blockId: graph.block.id, weekId: graph.week.id, note: nil, days: days,
            exerciseAdjustments: adjustments
        )
    }

    @Test("A week plan may carry only adjustments; Apply writes the factor")
    func sr_16ebe5d9_ak_wvd6_weekPlanFactorOnly() throws {
        let graph = try makeGraph()
        let validation = InterchangeWeekPlanValidator.validate(
            weekPlan(graph, adjustments: [Self.adjust(graph.pin.id, 0.9)]),
            state: try graph.weekState(), now: Self.date(0), calendar: Self.calendar
        )
        guard case .valid(let validated) = validation else {
            Issue.record("Expected a valid week plan, got \(validation)")
            return
        }
        #expect(validated.changes.isEmpty)
        #expect(validated.factorChanges.map(\.name) == ["Pin Bench"])
        _ = try InterchangeWeekPlanImporter.apply(
            validated, profileID: graph.profile.id, container: graph.container, now: Self.date(0), calendar: Self.calendar
        )
        #expect(try graph.freshPin().oneRMFactor == 0.9)
        // Issue #692: the exercise the main context held before the import shows it too.
        #expect(graph.pin.oneRMFactor == 0.9)
    }

    @Test("A week plan with neither days nor adjustments, or an invalid adjustment, is rejected")
    func sr_16ebe5d9_ak_wvd6_weekPlanRejects() throws {
        let graph = try makeGraph()
        func codes(_ plan: InterchangeWeekPlan) throws -> [InterchangePlanIssue.Code] {
            let validation = InterchangeWeekPlanValidator.validate(
                plan, state: try graph.weekState(), now: Self.date(0), calendar: Self.calendar
            )
            guard case .invalid(let errors, _) = validation else { return [] }
            return errors.map(\.code)
        }
        #expect(try codes(weekPlan(graph, adjustments: nil)) == [.emptyWeek])
        #expect(try codes(weekPlan(graph, adjustments: [Self.adjust(graph.pin.id, 2)])) == [.invalidVariationFactor])
        // Without the library in the state (an old caller), the variation is unknown.
        let blind = InterchangeWeekPlanValidator.validate(
            weekPlan(graph, adjustments: [Self.adjust(graph.pin.id, 0.9)]),
            state: InterchangeWeekPlanImporter.state(
                blocks: try graph.context.fetch(FetchDescriptor<TrainingBlock>()), profileID: graph.profile.id
            ),
            now: Self.date(0), calendar: Self.calendar
        )
        guard case .invalid(let errors, _) = blind else {
            Issue.record("Expected a rejection")
            return
        }
        #expect(errors.map(\.code) == [.unknownExercise])
    }
}
