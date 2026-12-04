import Testing
import Foundation
@testable import CapybaraTraining

/// What a hard set counts per muscle (issue #862): direct muscles 1, other shares of at least
/// 15 % half, the catalog's own direct muscles for squats and deadlifts.
@Suite("Muscle set credit")
struct MuscleSetCreditTests {

    // MARK: SR-47194c Count a hard set per muscle by its set credit

    @Test("Bench press: chest 1, triceps and shoulders 0.5; a share below 15 % counts nothing")
    func sr_cd47194c_ak_gpyh_generalRule() {
        let bench = MuscleSetCredit.credits(shares: [.chest: 0.5, .triceps: 0.3, .shoulders: 0.2])
        #expect(bench == [.chest: 1, .triceps: 0.5, .shoulders: 0.5])

        let row = MuscleSetCredit.credits(shares: [.latsUpperBack: 0.55, .biceps: 0.35, .forearms: 0.1])
        #expect(row == [.latsUpperBack: 1, .biceps: 1])          // 35 % is direct, 10 % nothing

        let lateral = MuscleSetCredit.credits(shares: [.shoulders: 0.86, .trapsNeck: 0.14])
        #expect(lateral == [.shoulders: 1])
    }

    @Test("Squats and deadlifts of the catalog count their named direct muscles fully")
    func sr_cd47194c_ak_stns_catalogDirectMuscles() throws {
        let entries = Dictionary(uniqueKeysWithValues: ExerciseCatalog.entries.map { ($0.slug, $0) })
        func credits(_ slug: String) throws -> [MuscleGroup: Double] {
            let entry = try #require(entries[slug])
            return MuscleSetCredit.credits(
                shares: entry.shares,
                override: ExerciseCatalog.directMuscleOverride(catalogKey: ExerciseCatalog.importKey(for: slug))
            )
        }
        // Squat: quads 40, glutes 30, lower back 15, core 15.
        #expect(try credits("squat") == [.quads: 1, .glutes: 1, .lowerBackErectors: 0.5, .core: 0.5])
        // Deadlift: lower back 30, glutes 25, hamstrings 25, lats/upper back 20.
        #expect(try credits("deadlift") == [
            .lowerBackErectors: 1, .glutes: 1, .hamstrings: 1, .latsUpperBack: 0.5
        ])
        #expect(ExerciseCatalog.directMuscleOverride(catalogKey: "capy.exercise.goblet-squat") == nil)
        #expect(ExerciseCatalog.directMuscleOverride(catalogKey: nil) == nil)
        #expect(ExerciseCatalog.directMuscleOverride(catalogKey: "custom.squat") == nil)
    }

    @Test("Shares count relative to their sum; ties all count; unnamed overrides are skipped; no shares, no credit")
    func sr_cd47194c_ak_jbx3_edgeCases() {
        // 4 : 3 : 1.5 : 1.5 of 10 is the squat's 40/30/15/15.
        #expect(MuscleSetCredit.credits(shares: [.quads: 4, .glutes: 3, .core: 1.5, .calves: 1.5])
            == [.quads: 1, .glutes: 0.5, .core: 0.5, .calves: 0.5])
        #expect(MuscleSetCredit.credits(shares: [.chest: 0.3, .triceps: 0.3, .shoulders: 0.3, .core: 0.1])
            == [.chest: 1, .triceps: 1, .shoulders: 1])
        #expect(MuscleSetCredit.credits(shares: [.quads: 0.7, .core: 0.3], override: [.quads, .glutes])
            == [.quads: 1, .core: 0.5])
        // A named muscle whose (edited) share fell below 15 % isn't direct.
        #expect(MuscleSetCredit.credits(shares: [.quads: 0.9, .glutes: 0.05, .core: 0.05], override: [.quads, .glutes])
            == [.quads: 1])
        // An override naming no muscle the exercise has falls back to the general rule.
        #expect(MuscleSetCredit.credits(shares: [.chest: 0.8, .triceps: 0.2], override: [.glutes])
            == [.chest: 1, .triceps: 0.5])
        #expect(MuscleSetCredit.credits(shares: [:]).isEmpty)
        #expect(MuscleSetCredit.credits(shares: [.chest: 0]).isEmpty)
        #expect(MuscleSetCredit.directMuscles(shares: [:]).isEmpty)
    }
}

/// The systemic load of a set (issue #862): the exercise's value times a weight for the RPE.
@Suite("Systemic load per set")
struct SystemicLoadTests {

    // MARK: SR-f06cb7 Weigh a set's systemic load by its RPE

    @Test("The RPE weight is 0.5, 0.7, 0.85, 1.0 at the anchors and linear in between")
    func sr_f4f06cb7_ak_ngv1_anchorsAndInterpolation() {
        let anchors: [(Double, Double)] = [(7, 0.5), (8, 0.7), (9, 0.85), (9.5, 1.0), (10, 1.0)]
        for (rpe, weight) in anchors {
            #expect(abs(SystemicLoad.intensityWeight(rpe: rpe) - weight) < 1e-9, "RPE \(rpe)")
        }
        #expect(abs(SystemicLoad.intensityWeight(rpe: 7.5) - 0.6) < 1e-9)
        #expect(abs(SystemicLoad.intensityWeight(rpe: 8.5) - 0.775) < 1e-9)
        #expect(abs(SystemicLoad.intensityWeight(rpe: 9.25) - 0.925) < 1e-9)
    }

    @Test("Below RPE 7, without RPE or without a positive systemic load a set counts nothing")
    func sr_f4f06cb7_ak_svbk_zeroCases() {
        #expect(SystemicLoad.intensityWeight(rpe: 6.5) == 0)
        #expect(SystemicLoad.intensityWeight(rpe: nil) == 0)
        #expect(SystemicLoad.setLoad(systemicLoad: 1, rpe: 6) == 0)
        #expect(SystemicLoad.setLoad(systemicLoad: 0, rpe: 10) == 0)
        #expect(SystemicLoad.setLoad(systemicLoad: -0.5, rpe: 10) == 0)
    }

    @Test("Deadlift 3 x 3 at RPE 10 is 2.85; a set of lateral raises at RPE 9 about 0.04")
    func sr_f4f06cb7_ak_zz5q_examples() {
        let deadlift = (0..<3).map { _ in SystemicLoad.setLoad(systemicLoad: 0.95, rpe: 10) }.reduce(0, +)
        #expect(abs(deadlift - 2.85) < 1e-9)
        #expect(abs(SystemicLoad.setLoad(systemicLoad: 0.05, rpe: 9) - 0.0425) < 1e-9)
    }

    @Test("A systemic load is named by one of five levels")
    func sr_ed3391dc6f9c_ak_x37m_levels() {
        let loads = [1.0, 0.9, 0.85, 0.6, 0.45, 0.3, 0.2, 0.1, 0.05]
        #expect(loads.map(SystemicLoad.level(of:)) == [
            .veryHigh, .veryHigh, .high, .high, .moderate, .moderate, .low, .low, .veryLow
        ])
        // A stored value a hair below a bound still reaches it; clearly below does not.
        #expect(SystemicLoad.level(of: 0.6 - 1e-9) == .high)
        #expect(SystemicLoad.level(of: 0.59) == .moderate)
    }
}
