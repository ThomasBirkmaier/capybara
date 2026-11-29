import Testing
@testable import CapybaraTraining

/// `MuscleShareNormalizer.rows(from:)`: raw shares normalized into integer percents that always
/// sum to 100, heaviest row first, drift absorbed by the largest row.
@Suite("MuscleShareNormalizer")
struct MuscleShareNormalizerTests {

    @Test("Shares normalize to percents summing to 100, heaviest-first")
    func sr_a4b0b436_ak_m4w8_normalizesHeaviestFirst() {
        let rows = MuscleShareNormalizer.rows(from: [.quads: 0.55, .glutes: 0.3, .latsUpperBack: 0.15])
        #expect(rows.map(\.percent).reduce(0, +) == 100)
        #expect(rows.map(\.group) == [.quads, .glutes, .latsUpperBack])
        #expect(rows.map(\.percent) == [55, 30, 15])
    }

    @Test("An even three-way split sums to 100 with drift folded into the largest row")
    func sr_a4b0b436_ak_m4w8_evenSplitFoldsDriftIntoLargestRow() {
        let rows = MuscleShareNormalizer.rows(from: [.quads: 1.0 / 3.0, .glutes: 1.0 / 3.0, .chest: 1.0 / 3.0])
        #expect(rows.map(\.percent).reduce(0, +) == 100)
        // Three equal shares round to 33 each (99 total); the first (tie-broken) row absorbs
        // the +1 drift.
        let percents = rows.map(\.percent)
        #expect(percents.filter { $0 == 34 }.count == 1)
        #expect(percents.filter { $0 == 33 }.count == 2)
    }

    @Test("Empty shares yield no rows")
    func sr_a4b0b436_ak_gpyg_emptySharesYieldNoRows() {
        #expect(MuscleShareNormalizer.rows(from: [:]).isEmpty)
    }

    @Test("A single share normalizes to 100")
    func sr_a4b0b436_ak_gpyg_singleShareNormalizesTo100() {
        let rows = MuscleShareNormalizer.rows(from: [.quads: 0.9])
        #expect(rows.map(\.percent) == [100])
    }

    @Test("Drift correction keeps the sum at exactly 100 when raw rounding under/overshoots")
    func sr_a4b0b436_ak_m4w8_driftCorrectionKeepsSumAt100() {
        // Values chosen so naive rounding would land off 100: three shares whose fractions
        // round down together.
        let rows = MuscleShareNormalizer.rows(from: [.quads: 0.503, .glutes: 0.252, .chest: 0.245])
        #expect(rows.map(\.percent).reduce(0, +) == 100)
    }

    @Test("A tiny share is floored to at least 1 percent, never 0")
    func sr_a4b0b436_ak_gpyg_tinyShareFloorsToAtLeastOnePercent() {
        let rows = MuscleShareNormalizer.rows(from: [.quads: 0.999, .glutes: 0.001])
        let smallRow = rows.first { $0.group == .glutes }
        #expect((smallRow?.percent ?? 0) >= 1)
        #expect(rows.map(\.percent).reduce(0, +) == 100)
    }
}
