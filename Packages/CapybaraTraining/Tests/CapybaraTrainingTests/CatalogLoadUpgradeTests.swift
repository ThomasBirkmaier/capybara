import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The one-time upgrade of already-seeded Pull-Up/Chin-Up/Dips from the legacy `bodyweight` load
/// to `bodyweightPlus` (issue #430).
@Suite("CatalogLoadUpgrade")
@MainActor
struct CatalogLoadUpgradeTests {

    // MARK: - Pure rule

    @Test("upgradedLoadRaw upgrades exactly the three catalog slugs while still on the legacy bodyweight raw")
    func sr_e1b5151a_ak_h6mn_ruleUpgradesTheThreeSlugs() {
        for slug in ["pull-up", "chin-up", "dips"] {
            #expect(
                ExerciseCatalog.upgradedLoadRaw(
                    catalogKey: ExerciseCatalog.importKey(for: slug), currentRaw: "bodyweight"
                ) == "bodyweightPlus"
            )
        }
    }

    @Test("upgradedLoadRaw leaves other catalog exercises, custom exercises and other raws alone")
    func sr_e1b5151a_ak_h6mn_ruleLeavesEverythingElse() {
        let pullUp = ExerciseCatalog.importKey(for: "pull-up")
        #expect(ExerciseCatalog.upgradedLoadRaw(
            catalogKey: ExerciseCatalog.importKey(for: "push-up"), currentRaw: "bodyweight"
        ) == nil)
        #expect(ExerciseCatalog.upgradedLoadRaw(catalogKey: nil, currentRaw: "bodyweight") == nil)
        #expect(ExerciseCatalog.upgradedLoadRaw(catalogKey: pullUp, currentRaw: nil) == nil)
        #expect(ExerciseCatalog.upgradedLoadRaw(catalogKey: pullUp, currentRaw: "loaded") == nil)
        #expect(ExerciseCatalog.upgradedLoadRaw(catalogKey: pullUp, currentRaw: "bodyweightPlus") == nil)
    }

    // MARK: - Integration

    private func exercise(_ slug: String, in context: ModelContext) throws -> Exercise {
        let key = ExerciseCatalog.importKey(for: slug)
        let all = try context.fetch(FetchDescriptor<Exercise>())
        return try #require(all.first { $0.catalogKey == key })
    }

    @Test("upgradeLoadDefaults flips legacy seeded exercises, leaves the rest, and a second run changes nothing")
    func sr_e1b5151a_ak_h6mn_upgradesSeededStoreOnce() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        try context.save()
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        // Simulate a store seeded before the catalog default moved: the legacy raw is persisted.
        let pullUp = try exercise("pull-up", in: context)
        let dips = try exercise("dips", in: context)
        let pushUp = try exercise("push-up", in: context)
        pullUp.loadModeRaw = "bodyweight"
        dips.loadModeRaw = "bodyweight"
        let chinUp = try exercise("chin-up", in: context)
        chinUp.loadModeRaw = "loaded" // an athlete override must survive

        #expect(ExerciseCatalog.upgradeLoadDefaults(context: context))
        #expect(pullUp.load == .bodyweightPlus)
        #expect(dips.load == .bodyweightPlus)
        #expect(chinUp.load == .loaded)
        #expect(pushUp.load == .bodyweight)

        // A second run is a no-op: upgraded values and the override stay as they are.
        #expect(ExerciseCatalog.upgradeLoadDefaults(context: context))
        #expect(pullUp.load == .bodyweightPlus)
        #expect(dips.load == .bodyweightPlus)
        #expect(chinUp.load == .loaded)
    }

    @Test("A fresh seed already carries the new default, so the upgrade has nothing to change")
    func sr_e1b5151a_ak_h6mn_freshSeedNeedsNoUpgrade() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        try context.save()
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let pullUp = try exercise("pull-up", in: context)
        #expect(pullUp.loadModeRaw == "bodyweightPlus")
        #expect(ExerciseCatalog.upgradeLoadDefaults(context: context))
        #expect(pullUp.loadModeRaw == "bodyweightPlus")
    }

    @Test("The upgrade zeroes weights that were stored invisibly while the exercise was plain bodyweight")
    func sr_e1b5151a_ak_h6mn_upgradeClearsHiddenWeights() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile(); profile.name = "Lifter"
        context.insert(profile)
        try context.save()
        ExerciseCatalog.seedDefaults(profile: profile, context: context)
        let pullUp = try exercise("pull-up", in: context)
        pullUp.loadModeRaw = "bodyweight"

        // A Pull-Up slot that kept a 60 kg plan from a swapped-out Lat Pulldown, logged at 60.
        let planned = PlannedExercise()
        planned.exercise = pullUp
        planned.plannedSets = 1
        planned.plannedWeightManual = 60
        context.insert(planned)
        let set = LoggedSet()
        set.reps = 8
        set.weight = 60
        set.completedAt = Date()
        set.exercise = planned
        context.insert(set)
        try context.save()

        #expect(ExerciseCatalog.upgradeLoadDefaults(context: context))
        #expect(pullUp.load == .bodyweightPlus)
        #expect(planned.plannedWeightManual == nil)
        #expect(set.weight == 0)
        #expect(!set.isSkipped)
    }
}
