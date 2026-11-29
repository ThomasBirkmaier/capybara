import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The first-launch "Starter block" (issue #261 part A): a fully-planned, immediately-trainable
/// block seeded at first launch — Active (not stuck in Planning), Mon/Wed/Fri, the same
/// full-body template on every day.
@Suite("StarterBlockSeeder")
@MainActor
struct StarterBlockSeederTests {

    private let calendar = Calendar(identifier: .gregorian)
    /// Monday, 2026-06-01 — a fixed reference date so weekday assertions are deterministic.
    private var referenceDate: Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1)) ?? Date()
    }

    private let templateSlugs = [
        "squat", "bench", "deadlift", "barbell-row", "overhead-press", "biceps-curl"
    ]
    private let expectedPlan: [String: (sets: Int, reps: Int, rpe: Double)] = [
        "squat": (3, 5, 7),
        "bench": (3, 5, 7),
        "deadlift": (1, 5, 7),
        "barbell-row": (3, 8, 7),
        "overhead-press": (3, 8, 7),
        "biceps-curl": (3, 12, 7)
    ]

    private func makeStore() throws -> (ModelContainer, AthleteProfile) {
        let container = try TestSchema.makeContainer()
        let profile = AthleteProfile()
        profile.name = "Lifter"
        container.mainContext.insert(profile)
        try container.mainContext.save()
        ExerciseCatalog.seedDefaults(profile: profile, context: container.mainContext)
        return (container, profile)
    }

    /// Regression for issue #351: the starter block is seeded before the athlete has any
    /// recorded 1RM (see `StarterBlockSeeder.seed`'s doc comment), so its frozen plan must come
    /// out empty — not silently reused from a stale default — leaving its suggestions to resolve
    /// live once the athlete enters maxes.
    @Test("Seeding with no recorded 1RMs produces a block with an empty frozen plan")
    func sr_a1bbbcd7_ak_d6c8_seedsWithEmptyFrozenPlanWhenNoSnapshots() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar
        )
        let seeded = try #require(block)

        #expect(seeded.plannedOneRepMaxes.isEmpty)
        #expect(seeded.plannedOneRepMaxesData == nil)
    }

    /// Regression for issue #351: the actual bug was at the production call sites (both defaulted
    /// `snapshots:` to `[]`), not inside `BlockPlanner.createBlock` itself — a test that passes
    /// `snapshots:` explicitly, or that only checks the no-snapshot case, would pass identically
    /// against the broken code. This drives the seeder through its own snapshot fetch: a profile
    /// *with* a recorded 1RM, effective before the seeded block's start date, must show up in the
    /// resulting block's frozen plan.
    @Test("Seeding with a prior recorded 1RM freezes it into the block's plan")
    func sr_a1bbbcd7_ak_d6c8_seedsFreezesExistingOneRepMax() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let squatKey = ExerciseCatalog.importKey(for: "squat")
        let squat = try #require(
            ((try? context.fetch(FetchDescriptor<Exercise>())) ?? [])
                .first { $0.profile?.id == profile.id && $0.catalogKey == squatKey }
        )

        // The seeded block starts at referenceDate + 1 day — date the snapshot safely before that.
        let snapshot = StrengthSnapshot()
        snapshot.effectiveDate = referenceDate
        snapshot.oneRepMaxes = [squat.id: 150]
        snapshot.profile = profile
        context.insert(snapshot)
        try context.save()

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar
        )
        let seeded = try #require(block)

        #expect(seeded.plannedOneRepMaxes[squat.id] == 150)
        #expect(seeded.plannedOneRepMaxesData != nil)
    }

    @Test("Seeds an Active block, skipping Planning")
    func sr_a1bbbcd7_ak_frcz_seedsActiveBlock() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar
        )
        let seeded = try #require(block)

        #expect(seeded.isPlanningFinished)
        #expect(BlockLifecycle.isActive(seeded.lifecycleCandidate))
        #expect(!BlockLifecycle.isInPlanning(seeded.lifecycleCandidate))
    }

    // MARK: - name: (issue #321 — the package carries no localization resources, so the shell
    // supplies its own localized name; this default is a non-localized fallback production
    // never relies on)

    @Test("Omitting name: yields the plain fallback")
    func sr_a1bbbcd7_ak_wt63_seedDefaultsToFallbackName() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar
        )
        let seeded = try #require(block)

        #expect(seeded.name == "Starter block")
    }

    @Test("Passing an explicit name: is honored")
    func sr_a1bbbcd7_ak_wt63_seedHonorsExplicitName() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar,
            name: "Anfängerblock"
        )
        let seeded = try #require(block)

        #expect(seeded.name == "Anfängerblock")
    }

    @Test("Materializes one day per default weekday, strictly after the reference date")
    func sr_a1bbbcd7_ak_hmyh_seedsExpectedDays() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar
        )
        let seeded = try #require(block)

        let days = seeded.allDays
        #expect(days.count == 3)
        let startOfReference = calendar.startOfDay(for: referenceDate)
        for day in days {
            let weekday = calendar.component(.weekday, from: day.date)
            #expect([2, 4, 6].contains(weekday), "unexpected weekday \(weekday)")
            #expect(day.date > startOfReference)
        }
    }

    @Test("Plans the full-body template onto every day, resolved against the seeded catalog")
    func sr_a1bbbcd7_ak_hmyh_seedsTemplateOnEveryDay() throws {
        let (container, profile) = try makeStore()
        let context = container.mainContext

        let block = StarterBlockSeeder.seed(
            profile: profile, context: context, referenceDate: referenceDate, calendar: calendar
        )
        let seeded = try #require(block)

        let expectedKeys = templateSlugs.map { ExerciseCatalog.importKey(for: $0) }
        for day in seeded.allDays {
            let planned = day.sortedExercises
            #expect(planned.count == templateSlugs.count)
            #expect(planned.map { $0.exercise?.catalogKey } == expectedKeys)

            for row in planned {
                guard
                    let catalogKey = row.exercise?.catalogKey,
                    let slug = templateSlugs.first(where: { ExerciseCatalog.importKey(for: $0) == catalogKey }),
                    let plan = expectedPlan[slug]
                else {
                    Issue.record("planned exercise didn't resolve to a template slug")
                    continue
                }
                #expect(row.plannedSets == plan.sets, "\(slug) sets")
                #expect(row.plannedReps == plan.reps, "\(slug) reps")
                #expect(row.targetRPE == plan.rpe, "\(slug) RPE")
                #expect(row.plannedWeightManual == nil, "\(slug) should have no manual weight")
                #expect(row.exercise?.profile?.id == profile.id, "\(slug) resolved to a foreign exercise")
                #expect(row.exercise?.isLoaded == true, "\(slug) should bear tonnage")
            }
        }
    }
}
