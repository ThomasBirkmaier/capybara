import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1125 (code review 14–28): the plan of a session arrives in it set by set, also once the
/// session was opened, and what counts as done does not change with the exercise's settings.
@Suite("Plan arrives in the session")
@MainActor
struct PlanArrivesInSessionTests {

    /// A planned day with one slot of squats, three sets of 5 at RPE 8, and the exercises to
    /// put in its place.
    private struct Fixture {
        let day = TrainingDay()
        let slot = PlannedExercise()
        let squat = Exercise(), pullUp = Exercise(), ringDip = Exercise()

        init(in context: ModelContext) throws {
            squat.name = "Squat"
            pullUp.name = "Pull-Up"
            pullUp.load = .bodyweight
            ringDip.name = "Ring Dip"
            for exercise in [squat, pullUp, ringDip] { context.insert(exercise) }
            context.insert(day)
            context.insert(slot)
            slot.exercise = squat
            slot.plannedSets = 3
            slot.plannedReps = 5
            slot.targetRPE = 8
            slot.day = day
            try context.save()
        }

        func session(_ context: ModelContext) -> SessionContext {
            SessionContext(context: context, allMetrics: [squat, pullUp, ringDip], snapshots: [], increment: 2.5)
        }
    }

    // MARK: - Review 14: a plan change reaches an opened session

    @Test("A plan changed after the session was opened lays out its open rows anew; the logged set stays")
    func sr_d4780c52_ak_tqrg_openRowsFollowThePlan() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        SessionLogStore().materializeSets(for: fixture.day, in: fixture.session(context))
        let first = try #require(slot.sortedLoggedSets.first)
        first.weight = 100
        first.completedAt = Date()
        try context.save()
        let openIDs = slot.sortedLoggedSets.dropFirst().map(\.id)

        let plans = (0..<5).map { _ in SetPlan(reps: 5, rpe: 8.5, weight: 110) }
        PlanSlotEdit.updateSetPlans(slot, to: plans, context: context)

        let rows = slot.sortedLoggedSets
        #expect(rows.count == 5)
        #expect(rows.map(\.setIndex) == [0, 1, 2, 3, 4])
        #expect(rows.first?.id == first.id)
        #expect(rows.first?.weight == 100)
        // The open rows still planned keep their ids, so values staged on them stay.
        #expect(Array(rows.map(\.id)[1...2]) == openIDs)
        #expect(rows.dropFirst().allSatisfy { row in !row.holdsRecordedValue })
        #expect(rows.map { slot.plan(for: $0).weight } == [110, 110, 110, 110, 110])

        // Back to two sets: the logged one stays, one open row is left.
        PlanSlotEdit.updateSetPlans(slot, to: Array(plans.prefix(2)), context: context)
        #expect(slot.sortedLoggedSets.count == 2)
        #expect(slot.sortedLoggedSets.first?.id == first.id)
    }

    // MARK: - Review 17: a deleted set doesn't shift the plan of the others

    @Test("Deleting the top set leaves each back-off row with the plan of its own set")
    func sr_d4780c52_ak_c88y_rowsKeepTheirPlannedSet() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        slot.updateSetPlans([
            SetPlan(reps: 3, rpe: 9, weight: 135),
            SetPlan(reps: 8, rpe: 7, weight: 107.5),
            SetPlan(reps: 8, rpe: 7, weight: 107.5)
        ])
        let store = SessionLogStore()
        let session = fixture.session(context)
        store.materializeSets(for: fixture.day, in: session)
        let top = try #require(slot.sortedLoggedSets.first)

        store.deleteSet(top, exercise: slot, in: session)

        let rows = slot.sortedLoggedSets
        #expect(rows.map(\.setIndex) == [0, 1])
        #expect(rows.map { slot.plan(for: $0).weight } == [107.5, 107.5])
        #expect(rows.map { slot.plan(for: $0).rpe } == [7, 7])
        // An added set is one beyond the plan: no plan line of its own.
        store.addSet(to: slot, day: fixture.day, in: session)
        let added = try #require(slot.sortedLoggedSets.last)
        #expect(added.planIndex == 3)
        #expect(slot.displayedPlan(for: added) == nil)
        #expect(slot.displayedPlan(for: rows[0])?.weight == 107.5)
    }

    // MARK: - Review 20: done doesn't follow the exercise's settings today

    @Test("An open row with the plan's reps is not done, also after weight becomes bodyweight; old finished days still count, also reopened")
    func sr_d4780c52_ak_yk9s_openRowsStayOpen() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        slot.exercise = fixture.ringDip
        SessionLogStore().materializeSets(for: fixture.day, in: fixture.session(context))
        let rows = slot.sortedLoggedSets
        for row in rows.prefix(2) {
            row.weight = 10
            row.reps = 5
            row.completedAt = Date()
        }
        for row in rows.dropFirst(2) { row.reps = 5 }
        #expect(slot.performedSets.count == 2)

        fixture.ringDip.load = .bodyweight
        #expect(rows.dropFirst(2).allSatisfy { $0.isSkipped })
        fixture.ringDip.load = .bodyweightPlus
        #expect(slot.performedSets.count == 2)

        // A finished day without any check-off was logged before check-offs were stored.
        for row in rows { row.completedAt = nil }
        #expect(slot.performedSets.isEmpty)
        fixture.day.status = .completed
        #expect(slot.performedSets.count == 3)
        // Reopened, they still count: they get the check-off they never had.
        _ = SessionLogStore().reopen(fixture.day, in: fixture.session(context))
        #expect(fixture.day.status == .planned)
        #expect(slot.performedSets.count == 3)
    }

    // MARK: - Review 26: a replacement shows no weight of the replaced exercise

    @Test("A bodyweight exercise done in place of a loaded one shows no planned weight")
    func sr_e8619db6_ak_cd12_replacementHidesForeignWeight() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let fixture = try Fixture(in: context)
        let slot = fixture.slot
        slot.plannedWeightManual = 60
        let plan = slot.plan(forSet: 0)
        #expect(slot.shownPlan(plan).weight == 60)

        slot.loggedExercise = fixture.pullUp
        #expect(!slot.planWeightsApply)
        #expect(slot.shownPlan(plan).weight == nil)
        #expect(slot.shownPlan(plan).reps == 5)
    }

    // MARK: - Review 24: pounds and typed weights

    @Test("135 lb is stored so that it reads back as 135 lb")
    func sr_ad78b3c0_ak_zjts_poundsReadBack() {
        let english = Locale(identifier: "en_US")
        for pounds in [135.0, 225, 45, 312.5] {
            let stored = SetWheelOptions.rounded(UnitSystem.lb.toKg(pounds))
            #expect(IOSFormat.weight(stored, unit: .lb, locale: english) == IOSFormat.weight(pounds, locale: english))
        }
    }

    @Test("A weight put into the typing field has no group separator and reads back as itself")
    func sr_ad78b3c0_ak_z47k_editableWeightReadsBack() {
        for locale in [Locale(identifier: "en_US"), Locale(identifier: "de_DE")] {
            let text = IOSFormat.editableWeight(1_050, unit: .kg, locale: locale)
            #expect(text == "1050")
            #expect(SetWheelOptions.typedWeight(text) == 1_050)
            #expect(SetWheelOptions.typedWeight(IOSFormat.editableWeight(62.5, unit: .kg, locale: locale)) == 62.5)
        }
    }

    // MARK: - Review 28: the starter block, plans while a session runs

    @Test("A deleted starter block stays deleted; a store with a block counts as seeded")
    func sr_a1bbbcd7_ak_n5d7_starterBlockOnce() {
        #expect(FirstLaunchSeedGate.shouldSeedStarterBlock(existingCount: 0, seededBefore: false))
        #expect(FirstLaunchSeedGate.marksStarterBlockSeeded(existingCount: 0, seeded: true))
        // The athlete deleted it: the store is empty again, but it was seeded before.
        #expect(!FirstLaunchSeedGate.shouldSeedStarterBlock(existingCount: 0, seededBefore: true))
        #expect(!FirstLaunchSeedGate.shouldSeedStarterBlock(existingCount: nil, seededBefore: false))
        #expect(FirstLaunchSeedGate.marksStarterBlockSeeded(existingCount: 2, seeded: false))
        #expect(!FirstLaunchSeedGate.marksStarterBlockSeeded(existingCount: nil, seeded: false))
    }

    @Test("Plans are looked for unless a workout or ride holds the stopwatch")
    func sr_89835c18_ak_s7d4_plansWaitOnlyForARunningSession() {
        let workout = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date()).encoded()
        let ride = ActiveRideState(dayId: UUID()).encoded()
        #expect(AppTabRouting.mayOfferPlans(workoutStateRaw: "", rideStateRaw: ""))
        #expect(!AppTabRouting.mayOfferPlans(workoutStateRaw: workout, rideStateRaw: ""))
        #expect(!AppTabRouting.mayOfferPlans(workoutStateRaw: "", rideStateRaw: ride))
    }
}
