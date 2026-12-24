import Foundation
import Testing
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #899: deleting an exercise keeps its name in past blocks and its 1RM entries leave.
@MainActor
struct ExerciseDeleteTests {
    @Test("A deleted exercise keeps its name in past plans and logs; its own 1RM entries go")
    func sr_17f0532d_ak_mmd6_nameStaysEntriesGo() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        let own = Exercise()
        own.name = "Alex's Press"
        own.profile = profile
        context.insert(own)
        let other = Exercise()
        other.name = "Squat"
        other.profile = profile
        context.insert(other)
        // Planned as itself in one block, logged in place of another exercise in a second.
        let planned = PlannedExercise()
        planned.exercise = own
        context.insert(planned)
        let swapped = PlannedExercise()
        swapped.exercise = other
        swapped.loggedExercise = own
        context.insert(swapped)
        let untouched = PlannedExercise()
        untouched.exercise = other
        context.insert(untouched)
        let snapshot = StrengthSnapshot()
        snapshot.profile = profile
        context.insert(snapshot)
        snapshot.oneRepMaxes = [own.id: 80, other.id: 140]
        try context.save()
        let ownID = own.id

        #expect(ExerciseLibrary.delete(own, context: context))

        #expect(try context.fetch(FetchDescriptor<Exercise>()).map(\.id) == [other.id])
        #expect(planned.exerciseNameSnapshot == "Alex's Press")
        #expect(swapped.exerciseNameSnapshot == "Alex's Press")
        #expect(untouched.exerciseNameSnapshot.isEmpty)
        #expect(snapshot.oneRepMaxes[ownID] == nil)
        #expect(snapshot.oneRepMaxes[other.id] == 140)
        #expect(!context.hasChanges)
    }

    /// Sets of 8 reps, rated and checked off, in `slot`.
    private func log(_ weights: [Double], seconds: Double? = nil, in slot: PlannedExercise, _ context: ModelContext) {
        for (index, weight) in weights.enumerated() {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = 8
            set.weight = weight
            set.durationSeconds = seconds
            set.completedAt = Date(timeIntervalSince1970: 1_766_000_000)
            set.exercise = slot
            context.insert(set)
        }
    }

    @Test("Sets logged for a deleted substitute keep its name and never go to the planned exercise")
    func sr_17f0532d_ak_pk14_substituteSetsStayItsOwn() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let bench = Exercise(), machine = Exercise()
        bench.name = "Bench Press"
        machine.name = "Alex's Press"
        for exercise in [bench, machine] { context.insert(exercise) }
        let logged = PlannedExercise(), open = PlannedExercise()
        for slot in [logged, open] {
            context.insert(slot)
            slot.exercise = bench
            slot.loggedExercise = machine
        }
        log([140, 140], in: logged, context)
        try context.save()
        #expect(ExerciseLibrary.recordedSetCount(of: machine, in: [logged, open]) == 2)
        #expect(ExerciseLibrary.recordedSetCount(of: bench, in: [logged, open]) == 0)

        #expect(ExerciseLibrary.delete(machine, context: context))
        #expect(logged.displayName == "Alex's Press")
        #expect(logged.effectiveExercise == nil)
        #expect(!bench.effectiveHistorySlots.contains { $0.id == logged.id })
        // The plan stays, for the weeks and blocks copied from it.
        #expect(logged.exercise?.id == bench.id)
        // Claude gets the sets under the deleted exercise's name, not as Bench Press.
        let record = InterchangeExportBuilder.slotRecord(logged)
        #expect(record.exerciseId == nil)
        #expect(record.exerciseName == "Alex's Press")
        #expect(logged.performedSets.count == 2)
        // Nothing logged yet: the plan stands.
        #expect(open.displayName == "Bench Press")
        #expect(open.effectiveExercise?.id == bench.id)
    }

    @Test("After a delete the same sets count as done as before, loaded, bodyweight or held")
    func sr_17f0532d_ak_g7fs_bodyweightAndHoldStayDone() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let press = Exercise(), pullUp = Exercise(), plank = Exercise()
        pullUp.load = .bodyweight
        plank.load = .bodyweight
        plank.target = .time
        let slots = [PlannedExercise(), PlannedExercise(), PlannedExercise()]
        for (slot, exercise) in zip(slots, [press, pullUp, plank]) {
            exercise.name = "Alex's Exercise"
            context.insert(exercise)
            context.insert(slot)
            slot.exercise = exercise
        }
        // The last press was confirmed without a weight: skipped, though stamped with its reps.
        log([100, 100, 0], in: slots[0], context)
        log([0, 0, 0], in: slots[1], context)
        log([0, 0], seconds: 45, in: slots[2], context)
        try context.save()
        #expect(slots.map(\.performedSets.count) == [2, 3, 2])

        for exercise in [press, pullUp, plank] { #expect(ExerciseLibrary.delete(exercise, context: context)) }
        #expect(slots.map(\.performedSets.count) == [2, 3, 2])
    }
}
