import Testing
import Foundation
@testable import CapybaraTraining

// MARK: - RPETable

@Suite("RPETable")
struct RPETableTests {

    @Test("1 rep @ RPE 10 is 100% of 1RM")
    func sr_3a7c1fe6_ak_vdpf_oneRepMax() {
        #expect(abs(RPETable.fraction(reps: 1, rpe: 10) - 1.0) < 0.0001)
    }

    @Test("5 reps @ RPE 8 maps to ~81% (e = 7 reps to failure)")
    func sr_3a7c1fe6_ak_vdpf_fiveAtEight() {
        #expect(abs(RPETable.fraction(reps: 5, rpe: 8) - 0.811) < 0.0001)
    }

    @Test("Fractional RPE interpolates between table rows")
    func sr_3a7c1fe6_ak_vdpf_fractionalRPE() {
        // reps 5 @ RPE 8.5 → e = 6.5 → halfway between e6 (0.837) and e7 (0.811) = 0.824.
        #expect(abs(RPETable.fraction(reps: 5, rpe: 8.5) - 0.824) < 0.0001)
    }

    @Test("RPE clamps to [6, 10] and reps clamp to the table tail")
    func sr_3a7c1fe6_ak_vdpf_clamping() {
        #expect(RPETable.fraction(reps: 1, rpe: 12) == RPETable.fraction(reps: 1, rpe: 10))
        #expect(RPETable.fraction(reps: 1, rpe: 3) == RPETable.fraction(reps: 1, rpe: 6))
        // reps 20 @ RPE 10 → e = 20, clamped to last entry (e15 = 0.628).
        #expect(abs(RPETable.fraction(reps: 20, rpe: 10) - 0.628) < 0.0001)
    }

    @Test("Non-positive reps yield 0")
    func sr_3a7c1fe6_ak_vdpf_zeroReps() {
        #expect(RPETable.fraction(reps: 0, rpe: 8) == 0)
    }
}

// MARK: - WeightSuggestion

@Suite("WeightSuggestion")
struct WeightSuggestionTests {

    @Test("Range is centred on 1RM × %1RM and rounded to 0.5 kg")
    func sr_16dd3940_ak_sh9g_range() throws {
        let range = try #require(WeightSuggestion.range(oneRM: 100, reps: 5, targetRPE: 8))
        // mid = 100 × 0.811 = 81.1 → 81.0; band ±2.5%.
        #expect(abs(range.mid - 81.0) < 0.0001)
        #expect(range.min < range.mid)
        #expect(range.max > range.mid)
        // All rounded to the plate increment.
        #expect(range.min.truncatingRemainder(dividingBy: 0.5) == 0)
        #expect(range.max.truncatingRemainder(dividingBy: 0.5) == 0)
    }

    @Test("Missing 1RM or unusable inputs return nil")
    func sr_16dd3940_ak_t6hy_nilCases() {
        #expect(WeightSuggestion.range(oneRM: nil, reps: 5, targetRPE: 8) == nil)
        #expect(WeightSuggestion.range(oneRM: 0, reps: 5, targetRPE: 8) == nil)
        #expect(WeightSuggestion.range(oneRM: 100, reps: 0, targetRPE: 8) == nil)
    }

    @Test("Rounding snaps to the nearest 0.5 kg")
    func sr_16dd3940_ak_sh9g_rounding() {
        #expect(WeightSuggestion.rounded(102.3) == 102.5)
        #expect(WeightSuggestion.rounded(101.2) == 101.0)
    }

    @Test("Range snaps every bound to the user's plate step")
    func sr_16dd3940_ak_sh9g_rangeSnapsToCustomIncrement() throws {
        // mid = 130 × 0.811 = 105.43, band 102.79–108.07 — none loadable with 2.5 kg plates.
        let range = try #require(
            WeightSuggestion.range(oneRM: 130, reps: 5, targetRPE: 8, increment: 2.5)
        )
        #expect(range.min == 102.5)
        #expect(range.mid == 105.0)
        #expect(range.max == 107.5)
        for value in [range.min, range.mid, range.max] {
            #expect(value.truncatingRemainder(dividingBy: 2.5) == 0)
        }
    }
}

// MARK: - ProgressionGenerator

@Suite("ProgressionGenerator")
struct ProgressionGeneratorTests {

    private func base(mainLift: Bool = false, weight: Double? = nil) -> ProgressionGenerator.ExercisePlan {
        ProgressionGenerator.ExercisePlan(
            plannedSets: 3, plannedReps: 5, targetRPE: 8,
            plannedWeightManual: weight, isMainLift: mainLift
        )
    }

    @Test("Iteration 0 returns the base unchanged")
    func sr_091e5274_ak_wwzq_iterationZero() {
        var config = ProgressionConfig(); config.setsDelta = 1
        let plan = ProgressionGenerator.plan(base: base(), type: .moreSets, config: config, iteration: 0)
        #expect(plan == base())
    }

    @Test("More weight raises a main lift's target RPE via negative RIR delta")
    func sr_091e5274_ak_wm0g_moreWeightMainLift() {
        var config = ProgressionConfig(); config.rirDelta = -0.5
        let plan = ProgressionGenerator.plan(base: base(mainLift: true), type: .moreWeight,
                                             config: config, iteration: 2)
        #expect(abs(plan.targetRPE - 9.0) < 0.0001)   // 8 − (−0.5 × 2) = 9
    }

    @Test("Main-lift target RPE clamps at 10")
    func sr_091e5274_ak_wm0g_mainLiftClamp() {
        var b = base(mainLift: true); b.targetRPE = 9.5
        var config = ProgressionConfig(); config.rirDelta = -0.5
        let plan = ProgressionGenerator.plan(base: b, type: .moreWeight, config: config, iteration: 2)
        #expect(plan.targetRPE == 10)
    }

    @Test("More weight adds kg to an accessory's manual planned weight")
    func sr_091e5274_ak_wm0g_moreWeightAccessory() {
        var config = ProgressionConfig(); config.weightDeltaAbsolute = 2.5
        let plan = ProgressionGenerator.plan(base: base(weight: 50), type: .moreWeight,
                                             config: config, iteration: 3)
        #expect(plan.plannedWeightManual == 57.5)   // 50 + 2.5 × 3
    }

    @Test("More sets and more reps scale with the iteration index")
    func sr_091e5274_ak_ffqv_moreSetsReps() {
        var sets = ProgressionConfig(); sets.setsDelta = 1
        #expect(ProgressionGenerator.plan(base: base(), type: .moreSets, config: sets, iteration: 2)
            .plannedSets == 5)
        var reps = ProgressionConfig(); reps.repsDelta = 2
        #expect(ProgressionGenerator.plan(base: base(), type: .moreReps, config: reps, iteration: 1)
            .plannedReps == 7)
    }

    @Test("Day shift repeats every whole week covering the base span")
    func sr_091e5274_ak_ffqv_dayShift() {
        #expect(ProgressionGenerator.dayShift(iteration: 0, baseSpanDays: 4) == 0)
        #expect(ProgressionGenerator.dayShift(iteration: 1, baseSpanDays: 4) == 7)
        #expect(ProgressionGenerator.dayShift(iteration: 2, baseSpanDays: 4) == 14)
        #expect(ProgressionGenerator.dayShift(iteration: 1, baseSpanDays: 13) == 14)
        // Exact-multiple-of-7 spans must still shift STRICTLY past the span, so the next
        // iteration never lands back on the base cycle's own last day.
        #expect(ProgressionGenerator.dayShift(iteration: 1, baseSpanDays: 7) == 14)
        #expect(ProgressionGenerator.dayShift(iteration: 1, baseSpanDays: 14) == 21)
        #expect(ProgressionGenerator.dayShift(iteration: 2, baseSpanDays: 7) == 28)
    }
}

// MARK: - TrainingDayMetrics

@Suite("TrainingDayMetrics")
struct TrainingDayMetricsTests {

    private func result(
        sets: Int, reps: Int, weight: Double?, rpe: Double?, mainLift: Bool
    ) -> TrainingDayMetrics.ExerciseResult {
        TrainingDayMetrics.ExerciseResult(
            sets: Array(repeating: .init(reps: reps, weight: weight, rpe: rpe), count: max(sets, 0)),
            isMainLift: mainLift
        )
    }

    @Test("Tonnage is Σ sets·reps·weight, ignoring unlogged exercises")
    func sr_603c4725_ak_hwwh_tonnage() {
        let results = [
            result(sets: 3, reps: 5, weight: 100, rpe: 8, mainLift: true),
            result(sets: 3, reps: 10, weight: 50, rpe: 7, mainLift: false),
            result(sets: 3, reps: 10, weight: nil, rpe: nil, mainLift: false)
        ]
        #expect(TrainingDayMetrics.tonnage(results) == 3000)
    }

    @Test("Per-set results: tonnage sums unequal sets, weightless sets contribute nothing")
    func sr_603c4725_ak_hwwh_perSetTonnage() {
        let mixed = TrainingDayMetrics.ExerciseResult(
            sets: [
                .init(reps: 5, weight: 100, rpe: 7),
                .init(reps: 3, weight: 110, rpe: 9),
                .init(reps: 5, weight: nil, rpe: nil)
            ],
            isMainLift: true
        )
        #expect(TrainingDayMetrics.tonnage([mixed]) == 830)
    }
}

// MARK: - CurrentDayResolver

@Suite("CurrentDayResolver")
struct CurrentDayResolverTests {

    private func day(_ offsetDays: Int, planned: Bool = true, from today: Date) -> CurrentDayResolver.Candidate {
        let date = Calendar.current.date(byAdding: .day, value: offsetDays, to: today) ?? today
        return CurrentDayResolver.Candidate(id: UUID(), date: date, isPlanned: planned)
    }

    // MARK: - currentDayID

    @Test("An overdue planned day wins over a still-planned day on today — a missed day is never skipped over")
    func sr_111322aa_ak_r9j7_today() {
        let now = Date()
        let overdue = day(-3, from: now)
        let candidates = [overdue, day(0, from: now), day(5, from: now)]
        #expect(CurrentDayResolver.currentDayID(in: candidates, today: now) == overdue.id)
    }

    @Test("An overdue planned day wins over a later upcoming one, with no day on today at all")
    func sr_111322aa_ak_r9j7_nextPlanned() {
        let now = Date()
        let overdue = day(-5, from: now)
        let candidates = [overdue, day(2, from: now), day(9, from: now)]
        #expect(CurrentDayResolver.currentDayID(in: candidates, today: now) == overdue.id)
    }

    @Test("Falls back to the most recent day when nothing is left to train (all completed/skipped)")
    func sr_111322aa_ak_t0cd_mostRecentPast() {
        let now = Date()
        let recent = day(-1, planned: false, from: now)
        let candidates = [day(-10, planned: false, from: now), recent, day(-4, planned: false, from: now)]
        #expect(CurrentDayResolver.currentDayID(in: candidates, today: now) == recent.id)
    }

    @Test("Empty input resolves to nil")
    func sr_111322aa_ak_t0cd_empty() {
        #expect(CurrentDayResolver.currentDayID(in: [], today: Date()) == nil)
    }

    @Test("Healthy case: an earlier completed day doesn't block a later planned one")
    func sr_111322aa_ak_r9j7_healthyCase() {
        let now = Date()
        let todayPlanned = day(0, from: now)
        let candidates = [day(-3, planned: false, from: now), todayPlanned, day(5, from: now)]
        #expect(CurrentDayResolver.currentDayID(in: candidates, today: now) == todayPlanned.id)
    }

    // MARK: - firstUnfinishedDayID

    @Test("Picks the earliest planned day, including an overdue one")
    func sr_111322aa_ak_zq3q_firstUnfinishedPicksEarliestPlanned() {
        let now = Date()
        let overdue = day(-6, from: now)
        let candidates = [day(3, from: now), overdue, day(0, from: now)]
        #expect(CurrentDayResolver.firstUnfinishedDayID(in: candidates) == overdue.id)
    }

    @Test("nil when every candidate is completed/skipped")
    func sr_111322aa_ak_zq3q_firstUnfinishedNilWhenNothingPlanned() {
        let now = Date()
        let candidates = [day(-2, planned: false, from: now), day(1, planned: false, from: now)]
        #expect(CurrentDayResolver.firstUnfinishedDayID(in: candidates) == nil)
    }

    @Test("Ignores completed/skipped days when choosing the earliest")
    func sr_111322aa_ak_zq3q_firstUnfinishedIgnoresFinishedDays() {
        let now = Date()
        let earliestPlanned = day(2, from: now)
        let candidates = [day(-10, planned: false, from: now), earliestPlanned, day(6, from: now)]
        #expect(CurrentDayResolver.firstUnfinishedDayID(in: candidates) == earliestPlanned.id)
    }
}
