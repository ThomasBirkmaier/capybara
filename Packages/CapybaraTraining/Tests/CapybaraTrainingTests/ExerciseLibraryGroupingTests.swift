import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `ExerciseLibraryGrouping`: the category/top-level clustering, breadcrumb titles, ordering
/// rules and search behind the settings library and the exercise picker.
@Suite("ExerciseLibraryGrouping")
@MainActor
struct ExerciseLibraryGroupingTests {

    private func makeProfile(_ name: String, context: ModelContext) -> AthleteProfile {
        let profile = AthleteProfile()
        profile.name = name
        context.insert(profile)
        return profile
    }

    private func makeCategory(
        _ name: String,
        sortOrder: Int = 0,
        profile: AthleteProfile,
        parent: ExerciseCategory? = nil,
        context: ModelContext
    ) -> ExerciseCategory {
        let category = ExerciseCategory()
        category.name = name
        category.sortOrder = sortOrder
        category.profile = profile
        category.parent = parent
        context.insert(category)
        return category
    }

    private func makeExercise(
        _ name: String,
        sortOrder: Int = 0,
        profile: AthleteProfile,
        category: ExerciseCategory? = nil,
        context: ModelContext
    ) -> Exercise {
        let exercise = Exercise()
        exercise.name = name
        exercise.sortOrder = sortOrder
        exercise.profile = profile
        exercise.category = category
        context.insert(exercise)
        return exercise
    }

    // MARK: - categories(from:)

    @Test("A child category under a parent gets a breadcrumb title, leaf title and parent title")
    func sr_003776d7_ak_zr3q_categoriesBuildsBreadcrumbForChild() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let parent = makeCategory("Lifts", sortOrder: 0, profile: profile, context: context)
        let child = makeCategory("Squat Variations", sortOrder: 1, profile: profile, parent: parent, context: context)
        let exerciseA = makeExercise("High-Bar Squat", profile: profile, category: child, context: context)
        let exerciseB = makeExercise("Low-Bar Squat", profile: profile, category: child, context: context)

        try context.save()

        let categories = ExerciseLibraryGrouping.categories(from: [exerciseA, exerciseB])
        #expect(categories.count == 1)
        let category = try #require(categories.first)
        #expect(category.title == "Lifts › Squat Variations")
        #expect(category.leafTitle == "Squat Variations")
        #expect(category.count == 2)
        #expect(category.parentTitle == "Lifts")
        #expect(category.parentID == parent.id)
    }

    @Test("Unclustered exercises fall into a trailing 'Other' category sorted last")
    func sr_003776d7_ak_jj1b_categoriesTrailingOtherBucket() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let category = makeCategory("Lifts", sortOrder: 0, profile: profile, context: context)
        let clustered = makeExercise("Squat", profile: profile, category: category, context: context)
        let uncategorized = makeExercise("Farmer Carry", profile: profile, context: context)

        try context.save()

        let categories = ExerciseLibraryGrouping.categories(from: [clustered, uncategorized])
        #expect(categories.count == 2)
        let other = try #require(categories.last)
        #expect(other.id == "ungrouped")
        #expect(other.categoryID == nil)
        #expect(other.title == "Other")
        #expect(other.topOrder == .max)
    }

    @Test("Exercises within a category order by (sortOrder, name)")
    func sr_003776d7_ak_jj1b_categoriesOrderBySortOrderThenName() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let category = makeCategory("Lifts", sortOrder: 0, profile: profile, context: context)
        let zebra = makeExercise("Zebra Row", sortOrder: 1, profile: profile, category: category, context: context)
        let apple = makeExercise("Apple Curl", sortOrder: 1, profile: profile, category: category, context: context)

        try context.save()

        let categories = ExerciseLibraryGrouping.categories(from: [zebra, apple])
        let names = try #require(categories.first).exercises.map(\.name)
        #expect(names == ["Apple Curl", "Zebra Row"])
    }

    // MARK: - topLevel(from:)

    @Test("A parent folds its children into sorted subgroups with a summed count")
    func sr_003776d7_ak_zr3q_topLevelFoldsChildrenIntoSubgroups() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let parent = makeCategory("Lifts", sortOrder: 0, profile: profile, context: context)
        let childA = makeCategory("Squat", sortOrder: 1, profile: profile, parent: parent, context: context)
        let childB = makeCategory("Bench", sortOrder: 0, profile: profile, parent: parent, context: context)
        let exerciseA = makeExercise("High-Bar Squat", profile: profile, category: childA, context: context)
        let exerciseB1 = makeExercise("Flat Bench", profile: profile, category: childB, context: context)
        let exerciseB2 = makeExercise("Incline Bench", profile: profile, category: childB, context: context)

        try context.save()

        let topLevel = ExerciseLibraryGrouping.topLevel(from: [exerciseA, exerciseB1, exerciseB2])
        #expect(topLevel.count == 1)
        let row = try #require(topLevel.first)
        #expect(row.hasSubgroups == true)
        #expect(row.count == 3)
        #expect(row.subgroups.map(\.leafTitle) == ["Bench", "Squat"])
    }

    @Test("A parentless leaf becomes its own top-level entry with no subgroups")
    func sr_003776d7_ak_zr3q_topLevelParentlessLeafIsOwnEntry() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let leaf = makeCategory("Warm-Up", sortOrder: 0, profile: profile, context: context)
        let exercise = makeExercise("Band Pull-Apart", profile: profile, category: leaf, context: context)

        try context.save()

        let topLevel = ExerciseLibraryGrouping.topLevel(from: [exercise])
        let row = try #require(topLevel.first)
        #expect(row.subgroups.isEmpty)
        #expect(row.hasSubgroups == false)
    }

    @Test("Top-level rows order by topOrder with 'Other' last")
    func sr_003776d7_ak_jj1b_topLevelOrdersByTopOrderOtherLast() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let second = makeCategory("Accessories", sortOrder: 1, profile: profile, context: context)
        let first = makeCategory("Lifts", sortOrder: 0, profile: profile, context: context)
        let exerciseFirst = makeExercise("Squat", profile: profile, category: first, context: context)
        let exerciseSecond = makeExercise("Curl", profile: profile, category: second, context: context)
        let uncategorized = makeExercise("Farmer Carry", profile: profile, context: context)

        try context.save()

        let topLevel = ExerciseLibraryGrouping.topLevel(from: [exerciseFirst, exerciseSecond, uncategorized])
        #expect(topLevel.map(\.title) == ["Lifts", "Accessories", "Other"])
    }

    // MARK: - search

    @Test("Search is case-insensitive")
    func sr_82584c11_ak_crjr_searchIsCaseInsensitive() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let bench = makeExercise("Bench Press", profile: profile, context: context)

        try context.save()

        let hits = ExerciseLibraryGrouping.search(in: [bench], query: "bench")
        #expect(hits.map(\.id) == [bench.id])
    }

    @Test("Search is diacritic-insensitive")
    func sr_82584c11_ak_crjr_searchIsDiacriticInsensitive() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let exercise = makeExercise("Bulgarian Café Split", profile: profile, context: context)

        try context.save()

        let hits = ExerciseLibraryGrouping.search(in: [exercise], query: "cafe")
        #expect(hits.map(\.id) == [exercise.id])
    }

    @Test("Empty and whitespace-only queries yield no hits")
    func sr_82584c11_ak_crjr_searchEmptyOrWhitespaceQueryYieldsNoHits() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let exercise = makeExercise("Bench Press", profile: profile, context: context)

        try context.save()

        #expect(ExerciseLibraryGrouping.search(in: [exercise], query: "").isEmpty)
        #expect(ExerciseLibraryGrouping.search(in: [exercise], query: "   ").isEmpty)
    }

    @Test("Search results order by (sortOrder, name)")
    func sr_82584c11_ak_prvx_searchOrdersBySortOrderThenName() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let zebra = makeExercise("Zebra Press", sortOrder: 1, profile: profile, context: context)
        let apple = makeExercise("Apple Press", sortOrder: 1, profile: profile, context: context)

        try context.save()

        let hits = ExerciseLibraryGrouping.search(in: [zebra, apple], query: "press")
        #expect(hits.map(\.name) == ["Apple Press", "Zebra Press"])
    }

    // MARK: - searchSubtitle(for:)

    @Test("A nested movement leaf's search subtitle carries its movement-group parent")
    func sr_82584c11_ak_dyqy_searchSubtitleNestedMovementLeaf() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let parent = makeCategory("Stretching", sortOrder: 0, profile: profile, context: context)
        let child = makeCategory("Legs", sortOrder: 0, profile: profile, parent: parent, context: context)
        let exercise = makeExercise("Calf Stretch", profile: profile, category: child, context: context)

        try context.save()

        #expect(ExerciseLibraryGrouping.searchSubtitle(for: exercise) == "Stretching › Legs")
    }

    @Test("A nested lift leaf's search subtitle carries its 'Lifts' parent, distinguishing it from a same-named movement leaf")
    func sr_82584c11_ak_dyqy_searchSubtitleNestedLiftLeafIsDistinguishableFromMovementLeaf() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let liftsParent = makeCategory("Lifts", sortOrder: 0, profile: profile, context: context)
        let liftsChild = makeCategory("Legs", sortOrder: 0, profile: profile, parent: liftsParent, context: context)
        let liftExercise = makeExercise("Leg Press", profile: profile, category: liftsChild, context: context)

        let stretchParent = makeCategory("Stretching", sortOrder: 1, profile: profile, context: context)
        let stretchChild = makeCategory(
            "Legs", sortOrder: 0, profile: profile, parent: stretchParent, context: context
        )
        let stretchExercise = makeExercise(
            "Calf Stretch", profile: profile, category: stretchChild, context: context
        )

        try context.save()

        #expect(ExerciseLibraryGrouping.searchSubtitle(for: liftExercise) == "Lifts › Legs")
        #expect(ExerciseLibraryGrouping.searchSubtitle(for: stretchExercise) == "Stretching › Legs")
        #expect(
            ExerciseLibraryGrouping.searchSubtitle(for: liftExercise)
                != ExerciseLibraryGrouping.searchSubtitle(for: stretchExercise)
        )
    }

    @Test("A top-level category's search subtitle is its bare name")
    func sr_82584c11_ak_dyqy_searchSubtitleTopLevelCategoryIsBareName() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let category = makeCategory("Warm-Up", sortOrder: 0, profile: profile, context: context)
        let exercise = makeExercise("Band Pull-Apart", profile: profile, category: category, context: context)

        try context.save()

        #expect(ExerciseLibraryGrouping.searchSubtitle(for: exercise) == "Warm-Up")
    }

    @Test("An uncategorized exercise has no search subtitle")
    func sr_82584c11_ak_dyqy_searchSubtitleUncategorizedIsNil() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let profile = makeProfile("Lifter", context: context)
        let exercise = makeExercise("Farmer Carry", profile: profile, context: context)

        try context.save()

        #expect(ExerciseLibraryGrouping.searchSubtitle(for: exercise) == nil)
    }
}
