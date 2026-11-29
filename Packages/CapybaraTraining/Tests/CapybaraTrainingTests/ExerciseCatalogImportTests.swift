import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Import invariants for the reconciled 306-entry catalog (issue #14): the exact kind histogram,
/// the four new movement groups, base/variation wiring, a few preserved slugs, and a clean
/// fresh-profile seed.
@Suite("ExerciseCatalog import (issue #14)")
@MainActor
struct ExerciseCatalogImportTests {

    @Test("The reconciled catalog has exactly 306 entries")
    func sr_af239016_ak_fkkn_totalCount() {
        #expect(ExerciseCatalog.entries.count == 306)
    }

    @Test("Kind histogram matches the reconciled import")
    func sr_af239016_ak_fkkn_kindHistogram() {
        var histogram: [ExerciseKind: Int] = [:]
        for entry in ExerciseCatalog.entries {
            histogram[entry.kind, default: 0] += 1
        }
        #expect(histogram[.mainLift] == 3)
        #expect(histogram[.variation] == 80)
        #expect(histogram[.accessory] == 143)
        #expect(histogram[.warmUp] == 19)
        #expect(histogram[.mobility] == 16)
        #expect(histogram[.stretch] == 22)
        #expect(histogram[.rehab] == 23)
    }

    @Test("The four movement groups exist, stay top-level, and own every movement entry only via a muscle-bucket child")
    func sr_af239016_ak_p7jj_movementGroups() {
        let movementSlugs: Set<String> = ["warm-up", "mobility", "stretching", "rehab"]
        let groupBySlug = ExerciseCatalog.groupBySlug
        for slug in movementSlugs {
            let group = groupBySlug[slug]
            #expect(group != nil, "\(slug) missing from ExerciseCatalog.groups")
            #expect(group?.parentSlug == nil, "\(slug) should stay top-level")
        }

        // Each movement group has a non-empty child set (the muscle buckets it actually uses).
        for slug in movementSlugs {
            let children = ExerciseCatalog.groups.filter { $0.parentSlug == slug }
            #expect(!children.isEmpty, "\(slug) has no muscle-bucket children")
        }

        // Every movement entry files into a child whose parent is one of the four movement
        // groups — never directly into a flat parent (issue #349).
        let movementKinds: Set<ExerciseKind> = [.warmUp, .mobility, .stretch, .rehab]
        for entry in ExerciseCatalog.entries where movementKinds.contains(entry.kind) {
            #expect(!movementSlugs.contains(entry.group), "\(entry.slug) files directly into a flat movement group")
            let group = groupBySlug[entry.group]
            #expect(group != nil, "\(entry.slug) group \(entry.group) is not declared in ExerciseCatalog.groups")
            #expect(
                group?.parentSlug.map(movementSlugs.contains) ?? false,
                "\(entry.slug) group \(entry.group) is not a child of a movement group"
            )
        }
    }

    @Test("Every declared group slug is unique and every child's parentSlug resolves to an existing group")
    func sr_af239016_ak_p7jj_groupSlugsAreUniqueAndResolve() {
        let slugs = ExerciseCatalog.groups.map(\.slug)
        #expect(Set(slugs).count == slugs.count, "Duplicate group slug in ExerciseCatalog.groups")

        let groupBySlug = ExerciseCatalog.groupBySlug
        for group in ExerciseCatalog.groups {
            if let parentSlug = group.parentSlug {
                #expect(groupBySlug[parentSlug] != nil, "\(group.slug)'s parent \(parentSlug) does not exist")
            }
        }
    }

    @Test("Movement entries carry no base/factor; mains have no base; variations resolve to a main lift")
    func sr_af239016_ak_tvny_kindShape() {
        let bySlug = Dictionary(uniqueKeysWithValues: ExerciseCatalog.entries.map { ($0.slug, $0) })
        for entry in ExerciseCatalog.entries {
            switch entry.kind {
            case .warmUp, .mobility, .stretch, .rehab:
                #expect(entry.baseSlug == nil, "\(entry.slug) movement entry has a base")
                #expect(entry.factor == nil, "\(entry.slug) movement entry has a factor")
            case .mainLift:
                #expect(entry.baseSlug == nil, "\(entry.slug) main lift has a base")
            case .variation:
                let base = entry.baseSlug.flatMap { bySlug[$0] }
                #expect(base?.kind == .mainLift, "\(entry.slug) variation base is not a main lift")
                #expect((entry.factor ?? 0) > 0, "\(entry.slug) variation factor is not > 0")
            case .accessory:
                break
            }
        }
    }

    @Test("A few preserved slugs survive the reconciliation")
    func sr_af239016_ak_fkkn_preservedSlugs() {
        let slugs = Set(ExerciseCatalog.entries.map(\.slug))
        let preserved = [
            "skullcrusher", "shrugs", "biceps-curl", "wrist-curl",
            "triceps-kickback", "bench-tempo", "pec-deck"
        ]
        for slug in preserved {
            #expect(slugs.contains(slug), "\(slug) missing from the reconciled catalog")
        }
    }

    @Test("Seeding a fresh profile yields the whole catalog across 29 categories with unique catalog keys")
    func sr_351992b0_ak_dzvq_freshSeedShape() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Lifter"
        context.insert(profile)
        try context.save()

        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let seeded = ((try? context.fetch(FetchDescriptor<Exercise>())) ?? [])
            .filter { $0.profile?.id == profile.id }
        #expect(seeded.count == ExerciseCatalog.entries.count)

        let categories = ((try? context.fetch(FetchDescriptor<ExerciseCategory>())) ?? [])
            .filter { $0.profile?.id == profile.id }
        #expect(categories.count == 29)

        let catalogKeys = seeded.compactMap(\.catalogKey)
        #expect(Set(catalogKeys).count == catalogKeys.count)
        #expect(catalogKeys.count == seeded.count)

        // "Lifts" is the new top-level parent of the ten lifting groups.
        let lifts = categories.first { $0.name == "Lifts" }
        #expect(lifts?.parent == nil)
        let liftingGroupNames: Set<String> = [
            "Main Lifts", "Squat Variations", "Bench Variations", "Deadlift Variations",
            "Legs", "Back", "Chest", "Shoulders", "Arms", "Core"
        ]
        #expect(Set(lifts?.sortedChildren.map(\.name) ?? []) == liftingGroupNames)

        // The four movement groups stay top-level.
        let movementNames: Set<String> = ["Warm-Up", "Mobility", "Stretching", "Rehab / Prehab"]
        for name in movementNames {
            let category = categories.first { $0.name == name }
            #expect(category?.parent == nil, "\(name) should stay top-level")
        }

        // A lifting exercise resolves up to "Lifts" via its category's parent.
        let legPress = seeded.first { $0.catalogKey == ExerciseCatalog.importKey(for: "leg-press") }
        #expect(legPress?.category?.parent?.name == "Lifts")

        // A movement exercise resolves up to its movement group via its muscle-bucket category's
        // parent (issue #349) — the mirror of the leg-press assertion above.
        let clamshell = seeded.first { $0.catalogKey == ExerciseCatalog.importKey(for: "clamshell") }
        #expect(clamshell?.category?.parent?.name == "Rehab / Prehab")
    }
}
