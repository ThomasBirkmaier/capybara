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
}
