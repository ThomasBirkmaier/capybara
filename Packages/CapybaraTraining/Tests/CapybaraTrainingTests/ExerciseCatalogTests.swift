import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The bundled default exercise catalog: value-data integrity plus the seeding contract
/// (idempotent, additive, variations wired to their base, built-ins non-deletable/editable).
@Suite("ExerciseCatalog")
@MainActor
struct ExerciseCatalogTests {

    // MARK: - Catalog value data

    @Test("Slugs are unique")
    func sr_af239016_ak_fkkn_uniqueSlugs() {
        let slugs = ExerciseCatalog.entries.map(\.slug)
        #expect(Set(slugs).count == slugs.count)
    }

    @Test("Low-Bar Squat has been removed as redundant with the main Squat lift")
    func sr_af239016_ak_gf8d_lowBarSquatRemoved() {
        #expect(!ExerciseCatalog.entries.contains {
            $0.slug == "squat-low-bar" || $0.slug == "low-bar-squat" || $0.name == "Low-Bar Squat"
        })
    }

    @Test("Muscle shares sum to 100 %, ≤4 groups, 5 % steps")
    func sr_af239016_ak_pptb_shareShape() {
        for entry in ExerciseCatalog.entries {
            let shares = entry.shares
            #expect(!shares.isEmpty, "\(entry.slug) has no muscle shares")
            #expect(shares.count <= 4, "\(entry.slug) exceeds 4 muscle groups")
            let sum = shares.values.reduce(0, +)
            #expect(abs(sum - 1.0) < 0.0001, "\(entry.slug) shares sum to \(sum)")
            for (group, value) in shares {
                #expect(value > 0, "\(entry.slug) has a non-positive share")
                let steps = (value * 20).rounded()               // 0.05 → 1 step
                #expect(abs(value * 20 - steps) < 0.0001, "\(entry.slug)/\(group) not a 5 % step")
            }
        }
    }

    @Test("Every entry's group resolves; group parents resolve")
    func sr_af239016_ak_p7jj_groupsResolve() {
        let bySlug = ExerciseCatalog.groupBySlug
        for entry in ExerciseCatalog.entries {
            #expect(bySlug[entry.group] != nil, "\(entry.slug) group \(entry.group) missing")
        }
        for group in ExerciseCatalog.groups {
            if let parent = group.parentSlug {
                #expect(bySlug[parent] != nil, "\(group.slug) parent \(parent) missing")
            }
        }
        // Main lifts sit in "Main Lifts"; each variation sits in its lift's "… Variations" group.
        let mainGroups: Set<String> = [
            "main-lifts", "squat-variations", "bench-variations", "deadlift-variations"
        ]
        for entry in ExerciseCatalog.entries where entry.kind == .mainLift || entry.baseSlug != nil {
            #expect(mainGroups.contains(entry.group), "\(entry.slug) not under a main-lift group")
        }
    }

    @Test("Variations reference a main-lift base; mains/accessories don't")
    func sr_af239016_ak_tvny_roles() {
        let bySlug = Dictionary(uniqueKeysWithValues: ExerciseCatalog.entries.map { ($0.slug, $0) })
        for entry in ExerciseCatalog.entries {
            if let baseSlug = entry.baseSlug {
                #expect(entry.kind != .mainLift, "\(entry.slug) is both a main lift and a variation")
                #expect(entry.factor != nil, "\(entry.slug) variation has no factor")
                let base = bySlug[baseSlug]
                #expect(base != nil, "\(entry.slug) base \(baseSlug) missing")
                #expect(base?.kind == .mainLift, "\(entry.slug) base is not a main lift")
            } else {
                #expect(entry.factor == nil, "\(entry.slug) has a factor without a base")
            }
        }
    }

    // MARK: - Measurement axes (SetTarget / SetLoad)

    @Test("No entry resolves to loaded + time (deferred combo invariant)")
    func sr_af239016_ak_rrrq_noLoadedTimeCombo() {
        for entry in ExerciseCatalog.entries {
            let resolvedTarget = entry.target ?? SetTarget.default(for: entry.kind)
            let resolvedLoad = entry.loaded ?? SetLoad.default(for: entry.kind)
            #expect(!(resolvedLoad == .loaded && resolvedTarget == .time), "\(entry.slug) is loaded+time")
        }
    }

    @Test("Every .stretch entry resolves to a time target")
    func sr_af239016_ak_rrrq_stretchEntriesResolveToTime() {
        for entry in ExerciseCatalog.entries where entry.kind == .stretch {
            let resolvedTarget = entry.target ?? SetTarget.default(for: entry.kind)
            #expect(resolvedTarget == .time, "\(entry.slug) is .stretch but resolves to \(resolvedTarget)")
        }
    }

    @Test("Canonical curated measurement cases")
    func sr_af239016_ak_rrrq_canonicalMeasurementCases() throws {
        func find(_ slug: String) throws -> ExerciseCatalog.Entry {
            try #require(ExerciseCatalog.entries.first { $0.slug == slug })
        }

        let jumpingJacks = try find("jumping-jacks")
        #expect((jumpingJacks.target ?? SetTarget.default(for: jumpingJacks.kind)) == .time)

        let pushUp = try find("push-up")
        #expect((pushUp.loaded ?? SetLoad.default(for: pushUp.kind)) == .bodyweight)

        let plank = try find("plank")
        #expect((plank.target ?? SetTarget.default(for: plank.kind)) == .time)
        #expect((plank.loaded ?? SetLoad.default(for: plank.kind)) == .bodyweight)

        let squat = try find("squat")
        #expect((squat.loaded ?? SetLoad.default(for: squat.kind)) == .loaded)
        #expect((squat.target ?? SetTarget.default(for: squat.kind)) == .reps)
    }

    @Test("Pull-Up, Chin-Up and Dips default to bodyweight + weight; push-up and lunges stay bodyweight (issue #430)")
    func sr_af239016_ak_gf8d_bodyweightPlusCatalogDefaults() throws {
        func load(_ slug: String) throws -> SetLoad {
            let entry = try #require(ExerciseCatalog.entries.first { $0.slug == slug })
            return entry.loaded ?? SetLoad.default(for: entry.kind)
        }
        #expect(try load("pull-up") == .bodyweightPlus)
        #expect(try load("chin-up") == .bodyweightPlus)
        #expect(try load("dips") == .bodyweightPlus)
        #expect(try load("push-up") == .bodyweight)
        #expect(try load("lunges") == .bodyweight)
    }

    // MARK: - Seeding

    private func makeProfile() throws -> (ModelContainer, AthleteProfile) {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile()
        profile.name = "Lifter"
        container.mainContext.insert(profile)
        try container.mainContext.save()
        return (container, profile)
    }

    private func exercises(
        _ profile: AthleteProfile, _ context: ModelContext
    ) -> [Exercise] {
        ((try? context.fetch(FetchDescriptor<Exercise>())) ?? [])
            .filter { $0.profile?.id == profile.id }
    }

    @Test("Fresh seed inserts the whole catalog with catalog keys")
    func sr_351992b0_ak_dzvq_freshSeed() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let seeded = exercises(profile, context)
        #expect(seeded.count == ExerciseCatalog.entries.count)
        #expect(seeded.allSatisfy { $0.catalogKey?.hasPrefix(ExerciseCatalog.catalogKeyPrefix) == true })
        #expect(seeded.allSatisfy { ExerciseCatalog.isBuiltIn($0) })
        // Deterministic per-profile ids.
        let squat = seeded.first { $0.catalogKey == ExerciseCatalog.importKey(for: "squat") }
        #expect(squat?.id == .builtInExerciseId(profileId: profile.id, slug: "squat"))
    }

    @Test("Fresh seed files exercises into their groups, lifting groups nested under \"Lifts\"")
    func sr_351992b0_ak_dzvq_freshSeedGroups() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let seeded = exercises(profile, context)
        #expect(seeded.allSatisfy { $0.category != nil })

        // Squat → "Main Lifts", nested under "Lifts"; High-Bar → "Squat Variations", same parent.
        let squat = seeded.first { $0.catalogKey == ExerciseCatalog.importKey(for: "squat") }
        #expect(squat?.category?.name == "Main Lifts")
        #expect(squat?.category?.parent?.name == "Lifts")
        let highBar = seeded.first { $0.catalogKey == ExerciseCatalog.importKey(for: "squat-high-bar") }
        #expect(highBar?.category?.name == "Squat Variations")
        #expect(highBar?.category?.parent?.name == "Lifts")
        // Leg Press → "Legs" (consolidated leg bucket), nested under "Lifts".
        let legPress = seeded.first { $0.catalogKey == ExerciseCatalog.importKey(for: "leg-press") }
        #expect(legPress?.category?.name == "Legs")
        #expect(legPress?.category?.parent?.name == "Lifts")

        // Category tree is deterministic and not duplicated: one category per catalog group.
        let categories = ((try? context.fetch(FetchDescriptor<ExerciseCategory>())) ?? [])
            .filter { $0.profile?.id == profile.id }
        #expect(categories.count == ExerciseCatalog.groups.count)
        let topLevelNames: Set<String> = ["Lifts", "Warm-Up", "Mobility", "Stretching", "Rehab / Prehab"]
        let liftingGroupNames: Set<String> = [
            "Main Lifts", "Squat Variations", "Bench Variations", "Deadlift Variations",
            "Legs", "Back", "Chest", "Shoulders", "Arms", "Core"
        ]
        #expect(Set(categories.filter { $0.parent == nil }.map(\.name)) == topLevelNames)
        #expect(Set(categories.filter { $0.parent?.name == "Lifts" }.map(\.name)) == liftingGroupNames)
        #expect(categories.first { $0.name == "Main Lifts" }?.id
            == .builtInExerciseClusterId(profileId: profile.id, slug: "main-lifts"))
    }

    @Test("Re-seed does not duplicate group categories")
    func sr_e1b5151a_ak_jq5z_idempotentGroups() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let categories = ((try? context.fetch(FetchDescriptor<ExerciseCategory>())) ?? [])
            .filter { $0.profile?.id == profile.id }
        #expect(categories.count == ExerciseCatalog.groups.count)
    }

    @Test("Flat-seeded (unclustered) built-ins are adopted into their group on re-seed")
    func sr_e1b5151a_ak_ypxk_migratesFlatSeed() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        // A prior build seeded exercises flat (no category).
        for entry in ExerciseCatalog.entries {
            let metric = Exercise()
            metric.id = .builtInExerciseId(profileId: profile.id, slug: entry.slug)
            metric.catalogKey = ExerciseCatalog.importKey(for: entry.slug)
            metric.profile = profile
            context.insert(metric)
        }
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let all = exercises(profile, context)
        #expect(all.count == ExerciseCatalog.entries.count)   // no duplicates
        #expect(all.allSatisfy { $0.category != nil })        // all adopted
        let squat = all.first { $0.catalogKey == ExerciseCatalog.importKey(for: "squat") }
        #expect(squat?.category?.name == "Main Lifts")
    }

    @Test("A user move out of the catalog group survives re-seed")
    func sr_e1b5151a_ak_tnkr_userMoveSurvives() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let mine = ExerciseCategory()
        mine.name = "My favorites"
        mine.profile = profile
        context.insert(mine)
        let squatKey = ExerciseCatalog.importKey(for: "squat")
        let squat = exercises(profile, context).first { $0.catalogKey == squatKey }
        squat?.category = mine
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let after = exercises(profile, context).first { $0.catalogKey == squatKey }
        #expect(after?.category?.name == "My favorites")
    }

    @Test("A built-in in an earlier layout's catalog category is re-filed into today's group")
    func sr_e1b5151a_ak_ypxk_refilesLegacyCatalogGroup() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        // Simulate a v1 layout that bundled a main lift with its variations under a per-lift
        // sub-category (deterministic id from the legacy slug "squat").
        let legacy = ExerciseCategory()
        legacy.id = .builtInExerciseClusterId(profileId: profile.id, slug: "squat")
        legacy.name = "Squat"
        legacy.profile = profile
        context.insert(legacy)
        let squatKey = ExerciseCatalog.importKey(for: "squat")
        let squat = exercises(profile, context).first { $0.catalogKey == squatKey }
        squat?.category = legacy
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let after = exercises(profile, context).first { $0.catalogKey == squatKey }
        #expect(after?.category?.name == "Main Lifts")   // re-filed out of the legacy category
        #expect(after?.category?.parent?.name == "Lifts")
    }

    @Test("An already-seeded parentless category stays parentless on re-seed (fresh-install-only nesting)")
    func sr_e1b5151a_ak_ypxk_existingParentlessCategoryStaysFlatOnReseed() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext

        // Simulate a store seeded before "Lifts" existed: "Main Lifts" as a top-level category
        // under its current, real deterministic id (as a pre-1.x layout would have left it).
        let mainLifts = ExerciseCategory()
        mainLifts.id = .builtInExerciseClusterId(profileId: profile.id, slug: "main-lifts")
        mainLifts.name = "Main Lifts"
        mainLifts.profile = profile
        context.insert(mainLifts)
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        // Category re-parenting only happens for categories created during this seed pass;
        // an already-existing category is found by id and never re-parented (`groupCluster`'s
        // early-return branch does not touch `parent`), so it stays flat even though the catalog
        // now nests "Main Lifts" under "Lifts".
        let after = ((try? context.fetch(FetchDescriptor<ExerciseCategory>())) ?? [])
            .first { $0.profile?.id == profile.id && $0.id == mainLifts.id }
        #expect(after?.name == "Main Lifts")
        #expect(after?.parent == nil)

        // Exercise re-filing still reaches existing stores: Squat is filed into this category.
        let squatKey = ExerciseCatalog.importKey(for: "squat")
        let squat = exercises(profile, context).first { $0.catalogKey == squatKey }
        #expect(squat?.category?.id == mainLifts.id)
    }

    @Test("Variations resolve to the seeded base's actual id")
    func sr_351992b0_ak_n056_variationWiring() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let byKey = Dictionary(uniqueKeysWithValues:
            exercises(profile, context).compactMap { def in def.catalogKey.map { ($0, def) } })
        let highBar = byKey[ExerciseCatalog.importKey(for: "squat-high-bar")]
        let squat = byKey[ExerciseCatalog.importKey(for: "squat")]
        #expect(highBar?.oneRMBaseExerciseId == squat?.id)
        #expect(highBar?.oneRMFactor == 0.9)
        #expect(squat?.kind == .mainLift)
        // The base id must resolve to a real, main-lift metric — never dangle.
        let base = exercises(profile, context).first { $0.id == highBar?.oneRMBaseExerciseId }
        #expect(base?.kind == .mainLift)
    }

    @Test("Re-seed is idempotent (no duplicates)")
    func sr_e1b5151a_ak_jq5z_idempotent() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        #expect(exercises(profile, context).count == ExerciseCatalog.entries.count)
    }

    @Test("Re-seed preserves user edits to a built-in")
    func sr_e1b5151a_ak_tnkr_editsSurvive() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let squatKey = ExerciseCatalog.importKey(for: "squat")
        let squat = exercises(profile, context).first { $0.catalogKey == squatKey }
        squat?.name = "My Squat"
        squat?.muscleShares = [.quads: 1.0]
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let after = exercises(profile, context).filter { $0.catalogKey == squatKey }
        #expect(after.count == 1)                       // not duplicated
        #expect(after.first?.name == "My Squat") // edit preserved
        #expect(after.first?.muscleShares == [.quads: 1.0])
    }

    @Test("A new catalog entry seeds on top of an existing library")
    func sr_e1b5151a_ak_y513_additiveOnUpdate() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        // Simulate a prior app version by pre-inserting every entry except one.
        let held = ExerciseCatalog.entries[0]
        for entry in ExerciseCatalog.entries.dropFirst() {
            let metric = Exercise()
            metric.id = .builtInExerciseId(profileId: profile.id, slug: entry.slug)
            metric.catalogKey = ExerciseCatalog.importKey(for: entry.slug)
            metric.profile = profile
            context.insert(metric)
        }
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let all = exercises(profile, context)
        #expect(all.count == ExerciseCatalog.entries.count)
        #expect(all.contains { $0.catalogKey == ExerciseCatalog.importKey(for: held.slug) })
    }

    @Test("User-authored exercises are not built-in")
    func sr_e1b5151a_ak_swkw_userExerciseNotBuiltIn() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        let mine = Exercise()
        mine.name = "Zercher Squat"
        mine.profile = profile
        context.insert(mine)
        #expect(!ExerciseCatalog.isBuiltIn(mine))
    }

    @Test("Ownership is id-based: a distinct AthleteProfile object sharing the same id doesn't duplicate the library")
    func sr_e1b5151a_ak_jq5z_idBasedOwnershipAvoidsDuplicateReseed() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        // A second, distinct AthleteProfile *object* carrying the same logical id (e.g. re-fetched
        // via a different context) must still be recognized as the same owner, not a foreign one.
        let sameIdProfile = AthleteProfile()
        sameIdProfile.id = profile.id
        sameIdProfile.name = profile.name
        context.insert(sameIdProfile)
        try context.save()

        ExerciseCatalog.seedDefaults(profile: sameIdProfile, context: context)

        #expect(exercises(profile, context).count == ExerciseCatalog.entries.count)
    }

    @Test("Re-seed persists a cluster's refreshed sortOrder even when no exercises change")
    func sr_e1b5151a_ak_ypxk_reseedPersistsClusterSortOrderRefresh() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let slug = "main-lifts"
        let clusterId = UUID.builtInExerciseClusterId(profileId: profile.id, slug: slug)
        let cluster = ((try? context.fetch(FetchDescriptor<ExerciseCategory>())) ?? [])
            .first { $0.id == clusterId }
        cluster?.sortOrder = 999
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        // Read from a fresh context so the assertion proves the refresh reached the store, not
        // just the mutated in-memory object.
        let freshContext = ModelContext(container)
        let refreshed = ((try? freshContext.fetch(FetchDescriptor<ExerciseCategory>())) ?? [])
            .first { $0.id == clusterId }
        #expect(refreshed?.sortOrder == ExerciseCatalog.groupOrder[slug])
    }

    // MARK: - seedDefaults(context:) — the context-only, first-launch entry point

    @Test("With one existing profile, seeds into it")
    func sr_351992b0_ak_q9h8_contextOnlySeedsIntoTheOnlyProfile() throws {
        let (container, profile) = try makeProfile()
        let context = container.mainContext

        ExerciseCatalog.seedDefaults(context: context)

        #expect(exercises(profile, context).count == ExerciseCatalog.entries.count)
    }

    @Test("With multiple profiles, seeds the one with the lowest sortOrder")
    func sr_351992b0_ak_q9h8_contextOnlySeedsLowestSortOrderProfile() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let second = AthleteProfile(); second.name = "Second"; second.sortOrder = 1
        context.insert(second)
        let first = AthleteProfile(); first.name = "First"; first.sortOrder = 0
        context.insert(first)
        try context.save()

        ExerciseCatalog.seedDefaults(context: context)

        #expect(exercises(first, context).count == ExerciseCatalog.entries.count)
        #expect(exercises(second, context).isEmpty)
    }

    @Test("With tied sortOrder, seeds the older (earlier createdAt) profile")
    func sr_351992b0_ak_q9h8_contextOnlySeedsOlderProfileOnSortOrderTie() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        let newer = AthleteProfile()
        newer.name = "Newer"; newer.sortOrder = 0
        newer.createdAt = Date(timeIntervalSince1970: 1_000)
        context.insert(newer)
        let older = AthleteProfile()
        older.name = "Older"; older.sortOrder = 0
        older.createdAt = Date(timeIntervalSince1970: 0)
        context.insert(older)
        try context.save()

        ExerciseCatalog.seedDefaults(context: context)

        #expect(exercises(older, context).count == ExerciseCatalog.entries.count)
        #expect(exercises(newer, context).isEmpty)
    }

    @Test("With zero profiles, seeding is a no-op")
    func sr_351992b0_ak_q9h8_contextOnlySeedIsNoOpWithoutAProfile() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext

        ExerciseCatalog.seedDefaults(context: context)

        let allExercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        let allProfiles = (try? context.fetch(FetchDescriptor<AthleteProfile>())) ?? []
        #expect(allExercises.isEmpty)
        #expect(allProfiles.isEmpty)
    }
}
