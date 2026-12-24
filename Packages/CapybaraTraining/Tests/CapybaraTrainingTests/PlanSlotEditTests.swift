import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `PlanSlotEdit`: replacing and removing an exercise in the plan of a session that may already be
/// trained in part (issue #1114).
@Suite("PlanSlotEdit")
@MainActor
struct PlanSlotEditTests {

    /// A session with one slot of three sets of squats, and the exercises to put in its place.
    private struct Fixture {
        let day = TrainingDay()
        let slot = PlannedExercise()
        let squat = Exercise(), pullUp = Exercise(), plank = Exercise()

        init(in context: ModelContext) throws {
            squat.name = "Squat"
            pullUp.name = "Pull-Up"
            pullUp.load = .bodyweight
            plank.name = "Plank"
            plank.load = .bodyweight
            plank.target = .time
            for exercise in [squat, pullUp, plank] { context.insert(exercise) }
            context.insert(day)
            context.insert(slot)
            slot.exercise = squat
            slot.plannedSets = 3
            slot.plannedReps = 5
            slot.targetRPE = 8
            slot.plannedWeightManual = 100
            slot.day = day
            try context.save()
        }
    }

    private func sessionContext(_ context: ModelContext, _ fixture: Fixture) -> SessionContext {
        SessionContext(
            context: context, allMetrics: [fixture.squat, fixture.pullUp, fixture.plank], snapshots: [],
            increment: 2.5
        )
    }

    @Test("Once a set is logged, or while skipped, the exercise is neither replaced nor removed, and its sets stay")
    func sr_cc27be99_ak_jnjd_trainedExerciseStays() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        SessionLogStore().materializeSets(for: fixture.day, in: sessionContext(context, fixture))
        #expect(PlanSlotEdit.canChange(slot))
        let first = try #require(slot.sortedLoggedSets.first)
        first.weight = 100
        first.completedAt = Date()
        try context.save()

        for status in [TrainingDayStatus.planned, .completed] {
            fixture.day.status = status
            #expect(!PlanSlotEdit.canChange(slot))
            #expect(!PlanSlotEdit.replace(slot, with: fixture.pullUp, context: context))
            #expect(!PlanSlotEdit.remove(slot, context: context))
        }
        #expect(slot.exercise?.id == fixture.squat.id)
        #expect(slot.plannedWeightManual == 100)
        #expect(slot.sortedLoggedSets.map(\.weight) == [100, 0, 0])
        #expect(try context.fetchCount(FetchDescriptor<PlannedExercise>()) == 1)

        first.weight = 0
        first.completedAt = nil
        #expect(PlanSlotEdit.canChange(slot))
        slot.status = .skipped
        #expect(!PlanSlotEdit.canChange(slot))
    }

    @Test("A deleted logged set that can still be brought back keeps its exercise in the plan")
    func sr_cc27be99_ak_jnjd_undoableSetKeepsItsExercise() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        let store = SessionLogStore()
        let session = sessionContext(context, fixture)
        store.materializeSets(for: fixture.day, in: session)
        let first = try #require(slot.sortedLoggedSets.first)
        first.weight = 100
        first.completedAt = Date()
        store.deleteSet(first, exercise: slot, in: session)
        let suite = "PlanSlotEditTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let drafts = SessionDraftStore(defaults: defaults)
        #expect(PlanSlotEdit.canChange(slot, drafts: drafts))

        drafts.save(store.model.draft, dayID: fixture.day.id)
        #expect(!PlanSlotEdit.canChange(slot, drafts: drafts))
        #expect(!PlanSlotEdit.replace(slot, with: fixture.pullUp, context: context, drafts: drafts))
        #expect(!PlanSlotEdit.remove(slot, context: context, drafts: drafts))
        #expect(slot.exercise?.id == fixture.squat.id)
    }

    @Test("A replacement clears what belonged to the old exercise, and the next opening lays out fresh open rows")
    func sr_cc27be99_ak_bx19_replacementStartsFresh() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        let store = SessionLogStore()
        let session = sessionContext(context, fixture)
        store.materializeSets(for: fixture.day, in: session)
        #expect(slot.sortedLoggedSets.map(\.reps) == [5, 5, 5])
        // A substitute picked in the gym, which would hide the new plan.
        slot.loggedExercise = fixture.plank

        #expect(PlanSlotEdit.replace(slot, with: fixture.pullUp, context: context))
        #expect(slot.effectiveExercise?.id == fixture.pullUp.id)
        #expect(slot.plannedWeightManual == nil)
        #expect(slot.plannedReps == 5)
        #expect(slot.loggedSets.isEmpty)

        // The old rows' five reps would read as three pull-up sets done.
        store.materializeSets(for: fixture.day, in: session)
        #expect(slot.loggedSets.count == 3)
        #expect(slot.performedSets.isEmpty)

        #expect(PlanSlotEdit.replace(slot, with: fixture.plank, context: context))
        #expect(slot.plannedDurationManual == fixture.plank.holdSeedSeconds)
    }

    @Test("An extra from the gym keeps one open row when replaced, and an untrained exercise can be removed")
    func sr_cc27be99_ak_bx19_extraAndRemoval() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let store = SessionLogStore()
        let extra = store.addExtra(fixture.squat, to: fixture.day, in: sessionContext(context, fixture))

        #expect(PlanSlotEdit.replace(extra, with: fixture.pullUp, context: context))
        #expect(extra.loggedSets.count == 1)
        #expect(extra.performedSets.isEmpty)

        #expect(PlanSlotEdit.remove(fixture.slot, context: context))
        #expect(fixture.day.sortedExercises.map(\.id) == [extra.id])
    }
}
