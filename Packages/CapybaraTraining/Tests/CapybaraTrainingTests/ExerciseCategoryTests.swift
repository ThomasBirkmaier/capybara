import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `ExerciseCategory.sortedChildren` / `.sortedExercises`: both sort ascending by `sortOrder`
/// regardless of the order the underlying `@Relationship` arrays were populated in.
@MainActor
@Suite("ExerciseCategory sorted accessors")
struct ExerciseCategoryTests {

    @Test("sortedChildren and sortedExercises order ascending by sortOrder, not insertion order")
    func sr_003776d7_ak_jj1b_sortedAccessorsOrderBySortOrder() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)

        let parent = ExerciseCategory()
        parent.name = "Parent"
        parent.profile = profile
        context.insert(parent)

        // Children inserted out of order: sortOrder 2, 0, 1.
        let childC = ExerciseCategory()
        childC.name = "C"; childC.sortOrder = 2; childC.profile = profile; childC.parent = parent
        context.insert(childC)

        let childA = ExerciseCategory()
        childA.name = "A"; childA.sortOrder = 0; childA.profile = profile; childA.parent = parent
        context.insert(childA)

        let childB = ExerciseCategory()
        childB.name = "B"; childB.sortOrder = 1; childB.profile = profile; childB.parent = parent
        context.insert(childB)

        // Exercises inserted out of order: sortOrder 1, 0.
        let exerciseSecond = Exercise()
        exerciseSecond.name = "Second"; exerciseSecond.sortOrder = 1
        exerciseSecond.profile = profile; exerciseSecond.category = parent
        context.insert(exerciseSecond)

        let exerciseFirst = Exercise()
        exerciseFirst.name = "First"; exerciseFirst.sortOrder = 0
        exerciseFirst.profile = profile; exerciseFirst.category = parent
        context.insert(exerciseFirst)

        try context.save()

        #expect(parent.sortedChildren.map(\.name) == ["A", "B", "C"])
        #expect(parent.sortedExercises.map(\.name) == ["First", "Second"])
    }
}
