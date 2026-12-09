import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `ExerciseLibrary.exercises(for:allMetrics:allClusters:)`: the training-root subtree filter —
/// the pre-library fallback, stale/foreign root ids, nested-descendant inclusion, per-profile
/// isolation — and its cycle-safety guard against a corrupt `ExerciseCategory.parent` chain.
@Suite("ExerciseLibrary")
@MainActor
struct ExerciseLibraryTests {

    private func makeProfile(_ name: String, context: ModelContext) -> AthleteProfile {
        let profile = AthleteProfile()
        profile.name = name
        context.insert(profile)
        return profile
    }

    private func makeCategory(
        _ name: String,
        profile: AthleteProfile,
        parent: ExerciseCategory? = nil,
        context: ModelContext
    ) -> ExerciseCategory {
        let category = ExerciseCategory()
        category.name = name
        category.profile = profile
        category.parent = parent
        context.insert(category)
        return category
    }

    private func makeExercise(
        _ name: String,
        profile: AthleteProfile,
        category: ExerciseCategory? = nil,
        context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.profile = profile
        exercise.category = category
        context.insert(exercise)
        return exercise
    }

    // MARK: - Issue #898: the library is flat; what groups still do is limit training

    @Test("With a group tree set, exercises in every subgroup of it count, however deep")
    func sr_003776d7_ak_zr3q_nestedSubgroupsCount() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = makeProfile("Lifter", context: context)
        let root = makeCategory("Lifts", profile: profile, context: context)
        let middle = makeCategory("Squat", profile: profile, parent: root, context: context)
        let leaf = makeCategory("Front", profile: profile, parent: middle, context: context)
        let outside = makeCategory("Mobility", profile: profile, context: context)
        profile.trainingRootCategoryId = root.id
        let deep = makeExercise("Front Squat", profile: profile, category: leaf, context: context)
        let shallow = makeExercise("Back Squat", profile: profile, category: middle, context: context)
        let other = makeExercise("Hip Opener", profile: profile, category: outside, context: context)
        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile, allMetrics: [deep, shallow, other], allClusters: [root, middle, leaf, outside]
        )
        #expect(Set(result.map(\.id)) == [deep.id, shallow.id])
    }

    @Test("Without a group tree every exercise of the profile counts, also one without a group")
    func sr_003776d7_ak_jj1b_everyExerciseWithoutTree() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = makeProfile("Lifter", context: context)
        let group = makeCategory("Lifts", profile: profile, context: context)
        let grouped = makeExercise("Squat", profile: profile, category: group, context: context)
        let loose = makeExercise("Own Exercise", profile: profile, context: context)
        try context.save()

        let result = ExerciseLibrary.exercises(for: profile, allMetrics: [grouped, loose], allClusters: [group])
        #expect(Set(result.map(\.id)) == [grouped.id, loose.id])
    }

    @Test("A group tree whose subgroups loop back into it is listed once and the listing finishes")
    func sr_003776d7_ak_qwf0_loopInsideTree() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = makeProfile("Lifter", context: context)
        let root = makeCategory("Lifts", profile: profile, context: context)
        let first = makeCategory("A", profile: profile, parent: root, context: context)
        let second = makeCategory("B", profile: profile, parent: first, context: context)
        // A corrupt chain: the tree's root points back into its own subgroup.
        root.parent = second
        profile.trainingRootCategoryId = root.id
        let exercise = makeExercise("Squat", profile: profile, category: second, context: context)
        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile, allMetrics: [exercise], allClusters: [root, first, second]
        )
        #expect(result.map(\.id) == [exercise.id])
    }

    @Test("A parent-chain cycle that never reaches the root terminates and excludes the exercise")
    func sr_003776d7_ak_b20v_cyclicParentChainTerminates() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let root = makeCategory("Root", profile: profile, context: context)

        // categoryA <-> categoryB form a cycle that never reaches `root`.
        let categoryA = makeCategory("A", profile: profile, context: context)
        let categoryB = makeCategory("B", profile: profile, context: context)
        categoryA.parent = categoryB
        categoryB.parent = categoryA

        profile.trainingRootCategoryId = root.id
        let exercise = makeExercise("Cycled Exercise", profile: profile, category: categoryA, context: context)

        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [exercise],
            allClusters: [root, categoryA, categoryB]
        )
        #expect(result.isEmpty)
    }

    @Test("No trainingRootCategoryId configured falls back to all of the profile's exercises")
    func sr_003776d7_ak_b20v_noRootConfiguredFallsBackToAllExercises() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        // trainingRootCategoryId left nil.
        let category = makeCategory("Push", profile: profile, context: context)
        let categorized = makeExercise("Bench Press", profile: profile, category: category, context: context)
        let uncategorized = makeExercise("Farmer Carry", profile: profile, context: context)

        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [categorized, uncategorized],
            allClusters: [category]
        )
        #expect(Set(result.map(\.id)) == Set([categorized.id, uncategorized.id]))
    }

    @Test("A stale root id that doesn't resolve to one of the profile's categories falls back")
    func sr_003776d7_ak_b20v_staleRootIdFallsBackToAllExercises() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let category = makeCategory("Push", profile: profile, context: context)
        let exercise = makeExercise("Bench Press", profile: profile, category: category, context: context)

        // Points at a category id that doesn't exist in allClusters.
        profile.trainingRootCategoryId = UUID()

        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [exercise],
            allClusters: [category]
        )
        #expect(result.map(\.id) == [exercise.id])
    }

    @Test("A configured root includes the root and nested descendants, excludes unrelated and uncategorized")
    func sr_003776d7_ak_b20v_rootConfiguredIncludesSubtreeOnly() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let root = makeCategory("Root", profile: profile, context: context)
        let child = makeCategory("Child", profile: profile, parent: root, context: context)
        let grandchild = makeCategory("Grandchild", profile: profile, parent: child, context: context)
        let unrelated = makeCategory("Unrelated", profile: profile, context: context)
        profile.trainingRootCategoryId = root.id

        let inRoot = makeExercise("In Root", profile: profile, category: root, context: context)
        let inChild = makeExercise("In Child", profile: profile, category: child, context: context)
        let inGrandchild = makeExercise("In Grandchild", profile: profile, category: grandchild, context: context)
        let inUnrelated = makeExercise("In Unrelated", profile: profile, category: unrelated, context: context)
        let uncategorized = makeExercise("Uncategorized", profile: profile, context: context)

        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [inRoot, inChild, inGrandchild, inUnrelated, uncategorized],
            allClusters: [root, child, grandchild, unrelated]
        )
        #expect(Set(result.map(\.id)) == Set([inRoot.id, inChild.id, inGrandchild.id]))
    }

    @Test("Another profile's exercises are excluded in every branch")
    func sr_003776d7_ak_bbtg_otherProfileExercisesExcludedInEveryBranch() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let otherProfile = makeProfile("Other Lifter", context: context)

        let root = makeCategory("Root", profile: profile, context: context)
        let ownExercise = makeExercise("Own Exercise", profile: profile, category: root, context: context)

        let otherCategory = makeCategory("Other Root", profile: otherProfile, context: context)
        let otherExercise = makeExercise(
            "Other Exercise",
            profile: otherProfile,
            category: otherCategory,
            context: context
        )

        try context.save()

        // No root configured (fallback branch): still only this profile's exercises.
        let fallbackResult = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [ownExercise, otherExercise],
            allClusters: [root, otherCategory]
        )
        #expect(fallbackResult.map(\.id) == [ownExercise.id])

        // Root configured (subtree branch): still only this profile's exercises.
        profile.trainingRootCategoryId = root.id
        try context.save()

        let subtreeResult = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [ownExercise, otherExercise],
            allClusters: [root, otherCategory]
        )
        #expect(subtreeResult.map(\.id) == [ownExercise.id])
    }

    @Test("A root category belonging to a different profile falls back")
    func sr_003776d7_ak_b20v_rootFromDifferentProfileFallsBack() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let otherProfile = makeProfile("Other Lifter", context: context)
        let otherProfilesCategory = makeCategory("Other Root", profile: otherProfile, context: context)

        // trainingRootCategoryId points at a category that exists, but belongs to otherProfile.
        profile.trainingRootCategoryId = otherProfilesCategory.id
        let exercise = makeExercise("Bench Press", profile: profile, context: context)

        try context.save()

        let result = ExerciseLibrary.exercises(
            for: profile,
            allMetrics: [exercise],
            allClusters: [otherProfilesCategory]
        )
        #expect(result.map(\.id) == [exercise.id])
    }
}
