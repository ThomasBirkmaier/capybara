import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

// MARK: - Per-set formula (pure)

/// The per-set strain curve (issue #216): `factor × reps × exp(k × (p − 1))` over the
/// RPE-table intensity `p`, calibrated so one all-out single costs ≈ 2.5× a full 6-rep
/// set @ RPE 6.
@Suite("Strain formula")
struct StrainFormulaTests {

    @Test("1 rep @ RPE 10 (p = 100 %) is exactly the bare factor")
    func sr_841e216e_ak_kr7j_maxSingle() {
        #expect(abs(Strain.setStrain(factor: 1.0, reps: 1, rpe: 10) - 1.0) < 0.0001)
        #expect(abs(Strain.setStrain(factor: 0.65, reps: 1, rpe: 10) - 0.65) < 0.0001)
    }

    @Test("Calibration: 1×@RPE10 ≈ 2.5× a full 6-rep set @ RPE 6 at equal factor")
    func sr_841e216e_ak_kr7j_calibration() {
        let single = Strain.setStrain(factor: 0.9, reps: 1, rpe: 10)
        let sixAtSix = Strain.setStrain(factor: 0.9, reps: 6, rpe: 6)
        // p(6 reps, RPE 6) = 0.739 → 6 × exp(10.4 × −0.261) ≈ 0.3975 per unit factor.
        #expect(abs(sixAtSix / 0.9 - 0.3975) < 0.001)
        #expect(abs(single / sixAtSix - 2.5) < 0.05)
    }

    @Test("Non-positive reps produce 0")
    func sr_841e216e_ak_kr7j_zeroReps() {
        #expect(Strain.setStrain(factor: 1.0, reps: 0, rpe: 10) == 0)
        #expect(Strain.setStrain(factor: 1.0, reps: -3, rpe: 8) == 0)
    }

    @Test("At equal reps and factor, a higher RPE strains more")
    func sr_841e216e_ak_kr7j_rpeMonotonic() {
        let hard = Strain.setStrain(factor: 0.5, reps: 5, rpe: 9)
        let easy = Strain.setStrain(factor: 0.5, reps: 5, rpe: 7)
        #expect(hard > easy)
    }

    @Test("Kind defaults: lifting kinds carry one, movement kinds none; bearsStrain agrees")
    func sr_841e216e_ak_sszt_kindDefaults() {
        #expect(Strain.defaultFactor(for: .mainLift) == 0.9)
        #expect(Strain.defaultFactor(for: .variation) == 0.85)
        #expect(Strain.defaultFactor(for: .accessory) == 0.3)
        for kind in ExerciseKind.allCases {
            #expect(Strain.bearsStrain(kind) == (Strain.defaultFactor(for: kind) != nil))
        }
    }
}

// MARK: - Factor resolution + planned aggregation (models)

/// Effective-factor fallback chain (own → base's, single level → kind default; nil for
/// movement kinds) and the planned per-slot aggregation over `resolvedSetPlans`.
@Suite("Strain resolution")
@MainActor
struct StrainResolutionTests {

    private struct Store {
        var container: ModelContainer
        var context: ModelContext { container.mainContext }
    }

    private func makeStore() throws -> Store {
        Store(container: try TestSchema.makeContainer())
    }

    private func makeExercise(
        _ name: String, kind: ExerciseKind, strain: Double? = nil,
        baseId: UUID? = nil, target: SetTarget? = nil, store: Store
    ) -> Exercise {
        let metric = Exercise()
        metric.name = name
        metric.kind = kind
        metric.strainFactor = strain
        metric.oneRMBaseExerciseId = baseId
        if let target { metric.target = target }
        store.context.insert(metric)
        return metric
    }

    private func plan(
        _ metric: Exercise, sets: Int, reps: Int, rpe: Double, store: Store
    ) -> PlannedExercise {
        let slot = PlannedExercise()
        slot.exercise = metric
        slot.plannedSets = sets
        slot.plannedReps = reps
        slot.targetRPE = rpe
        store.context.insert(slot)
        return slot
    }

    @Test("An own factor wins over the base's and the kind default")
    func sr_841e216e_ak_sszt_ownFactorWins() throws {
        let store = try makeStore()
        let base = makeExercise("Squat", kind: .mainLift, strain: 0.95, store: store)
        let variation = makeExercise(
            "Front Squat", kind: .variation, strain: 0.7, baseId: base.id, store: store
        )
        #expect(Strain.effectiveFactor(for: variation, allMetrics: [base, variation]) == 0.7)
    }

    @Test("A nil variation inherits its base's factor (single level)")
    func sr_841e216e_ak_sszt_variationInheritsBase() throws {
        let store = try makeStore()
        let base = makeExercise("Squat", kind: .mainLift, strain: 0.95, store: store)
        let variation = makeExercise("Front Squat", kind: .variation, baseId: base.id, store: store)
        #expect(Strain.effectiveFactor(for: variation, allMetrics: [base, variation]) == 0.95)
    }

    @Test("A nil variation with a nil base (or a dangling base id) gets the kind default")
    func sr_841e216e_ak_sszt_variationFallsToKindDefault() throws {
        let store = try makeStore()
        let bareBase = makeExercise("Squat", kind: .mainLift, store: store)
        let variation = makeExercise("Front Squat", kind: .variation, baseId: bareBase.id, store: store)
        #expect(Strain.effectiveFactor(for: variation, allMetrics: [bareBase, variation]) == 0.85)

        let dangling = makeExercise("Ghost Squat", kind: .variation, baseId: UUID(), store: store)
        #expect(Strain.effectiveFactor(for: dangling, allMetrics: [bareBase, dangling]) == 0.85)
    }

    @Test("Non-positive stored factors fall through to the next fallback")
    func sr_841e216e_ak_sszt_nonPositiveFactorsIgnored() throws {
        let store = try makeStore()
        let zeroBase = makeExercise("Squat", kind: .mainLift, strain: 0, store: store)
        #expect(Strain.effectiveFactor(for: zeroBase, allMetrics: [zeroBase]) == 0.9)
        let variation = makeExercise("Front Squat", kind: .variation, strain: -1, baseId: zeroBase.id, store: store)
        #expect(Strain.effectiveFactor(for: variation, allMetrics: [zeroBase, variation]) == 0.85)
    }

    @Test("Nil main lifts and accessories get their kind default")
    func sr_841e216e_ak_sszt_kindDefaultsResolve() throws {
        let store = try makeStore()
        let main = makeExercise("Deadlift", kind: .mainLift, store: store)
        let accessory = makeExercise("Curl", kind: .accessory, store: store)
        #expect(Strain.effectiveFactor(for: main, allMetrics: [main, accessory]) == 0.9)
        #expect(Strain.effectiveFactor(for: accessory, allMetrics: [main, accessory]) == 0.3)
    }

    @Test("Movement kinds bear no strain, even with a stored factor")
    func sr_841e216e_ak_gq7m_movementKindsBearNone() throws {
        let store = try makeStore()
        let rehab = makeExercise("Band Work", kind: .rehab, strain: 0.5, store: store)
        #expect(Strain.effectiveFactor(for: rehab, allMetrics: [rehab]) == nil)
        let slot = plan(rehab, sets: 3, reps: 10, rpe: 8, store: store)
        #expect(Strain.plannedStrain(slot, allMetrics: [rehab]) == 0)
    }

    @Test("Planned strain sums the resolved set plans, per-set overrides included")
    func sr_841e216e_ak_gq7m_plannedAggregation() throws {
        let store = try makeStore()
        let accessory = makeExercise("Barbell Row", kind: .accessory, strain: 0.7, store: store)
        let uniform = plan(accessory, sets: 3, reps: 5, rpe: 8, store: store)
        let perSet = Strain.setStrain(factor: 0.7, reps: 5, rpe: 8)
        #expect(abs(Strain.plannedStrain(uniform, allMetrics: [accessory]) - 3 * perSet) < 0.0001)

        // Top set + backoffs via per-set overrides: each row weighs in with its own intensity.
        let topSet = plan(accessory, sets: 3, reps: 5, rpe: 8, store: store)
        topSet.setPlanOverrides = [
            SetPlan(reps: 3, rpe: 9), SetPlan(reps: 5, rpe: 8), SetPlan(reps: 5, rpe: 8)
        ]
        let expected = Strain.setStrain(factor: 0.7, reps: 3, rpe: 9) + 2 * perSet
        #expect(abs(Strain.plannedStrain(topSet, allMetrics: [accessory]) - expected) < 0.0001)
    }

    @Test(".time-target exercises and log-only extras produce no strain")
    func sr_841e216e_ak_gq7m_timeAndLogOnlyExcluded() throws {
        let store = try makeStore()
        let plank = makeExercise("Plank", kind: .accessory, strain: 0.2, target: .time, store: store)
        let hold = plan(plank, sets: 3, reps: 0, rpe: 8, store: store)
        #expect(Strain.plannedStrain(hold, allMetrics: [plank]) == 0)

        let accessory = makeExercise("Curl", kind: .accessory, strain: 0.2, store: store)
        let logOnly = plan(accessory, sets: 0, reps: 0, rpe: 0, store: store)
        #expect(Strain.plannedStrain(logOnly, allMetrics: [accessory]) == 0)

        let empty = plan(accessory, sets: 3, reps: 8, rpe: 8, store: store)
        empty.exercise = nil
        #expect(Strain.plannedStrain(empty, allMetrics: [accessory]) == 0)
    }
}

// MARK: - Catalog curation

/// The hand-curated strain column of the bundled catalog (issue #216): explicit main-lift
/// values, inherit-by-default variations, a value on every accessory, none on movement work.
@Suite("Catalog strain curation")
@MainActor
struct CatalogStrainTests {

    @Test("Main lifts carry the decided anchors: deadlift 1.0, squat 0.95, bench 0.65")
    func sr_841e216e_ak_sszt_mainLiftAnchors() {
        let bySlug = Dictionary(uniqueKeysWithValues: ExerciseCatalog.entries.map { ($0.slug, $0) })
        #expect(bySlug["deadlift"]?.strainFactor == 1.0)
        #expect(bySlug["squat"]?.strainFactor == 0.95)
        #expect(bySlug["bench"]?.strainFactor == 0.65)
    }

    @Test("Every accessory has a strain; movement entries none; all values in (0…1] on 0.05 steps")
    func sr_841e216e_ak_bdk6_curationShape() {
        for entry in ExerciseCatalog.entries {
            switch entry.kind {
            case .accessory:
                #expect(entry.strainFactor != nil, "\(entry.slug) accessory has no strain")
            case .warmUp, .mobility, .stretch, .rehab:
                #expect(entry.strainFactor == nil, "\(entry.slug) movement entry has a strain")
            case .mainLift, .variation:
                break   // mains always, variations sometimes — shape-checked below.
            }
            guard let strain = entry.strainFactor else { continue }
            #expect(strain > 0 && strain <= 1, "\(entry.slug) strain \(strain) out of (0…1]")
            let steps = (strain * 20).rounded()                  // 0.05 → 1 step
            #expect(abs(strain * 20 - steps) < 0.0001, "\(entry.slug) strain not a 0.05 step")
        }
    }

    @Test("Seeding maps the entry strain onto the exercise; inherit-variations stay nil")
    func sr_841e216e_ak_sszt_seedingMapsStrain() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        context.insert(profile)
        ExerciseCatalog.seedDefaults(profile: profile, context: context)

        let metrics = try context.fetch(FetchDescriptor<Exercise>())
        let byKey = Dictionary(uniqueKeysWithValues: metrics.compactMap { metric in
            metric.catalogKey.map { ($0, metric) }
        })
        #expect(byKey["capy.exercise.deadlift"]?.strainFactor == 1.0)
        #expect(byKey["capy.exercise.good-morning"]?.strainFactor == 0.75)
        // Front squat has no explicit entry value — it inherits the squat's 0.95 at resolution
        // time instead of materializing a copy.
        let frontSquat = try #require(byKey["capy.exercise.squat-front"])
        #expect(frontSquat.strainFactor == nil)
        #expect(Strain.effectiveFactor(for: frontSquat, allMetrics: metrics) == 0.95)
    }
}
