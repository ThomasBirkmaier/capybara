import Foundation
import Testing
@testable import CapybaraTraining

/// `VariationShareSeed.rows(...)`: seeds a `.variation` exercise's muscle-distribution rows from
/// its base exercise's shares — only on a genuine base pick while the current rows are empty.
@Suite("VariationShareSeed")
struct VariationShareSeedTests {
    private let baseAId = UUID()
    private let baseBId = UUID()

    @Test("A genuine create-flow pick seeds rows summing to 100")
    func sr_a4b0b436_ak_sqhh_genuinePickSeedsRows() {
        let rows = VariationShareSeed.rows(
            isVariation: true,
            currentRowsEmpty: true,
            newBaseId: baseAId,
            persistedBaseId: nil,
            baseShares: [.quads: 0.7, .glutes: 0.3]
        )
        #expect(rows != nil)
        #expect(rows?.map(\.percent).reduce(0, +) == 100)
    }

    @Test("Not a variation never seeds")
    func sr_a4b0b436_ak_sqhh_notAVariationReturnsNil() {
        let rows = VariationShareSeed.rows(
            isVariation: false,
            currentRowsEmpty: true,
            newBaseId: baseAId,
            persistedBaseId: nil,
            baseShares: [.quads: 0.7, .glutes: 0.3]
        )
        #expect(rows == nil)
    }

    @Test("Existing rows are never overwritten")
    func sr_a4b0b436_ak_sqhh_nonEmptyRowsReturnsNil() {
        let rows = VariationShareSeed.rows(
            isVariation: true,
            currentRowsEmpty: false,
            newBaseId: baseAId,
            persistedBaseId: nil,
            baseShares: [.quads: 0.7, .glutes: 0.3]
        )
        #expect(rows == nil)
    }

    @Test("The programmatic loadOnce base set (newBaseId == persistedBaseId) is ignored")
    func sr_a4b0b436_ak_sqhh_loadOnceProgrammaticSetReturnsNil() {
        let rows = VariationShareSeed.rows(
            isVariation: true,
            currentRowsEmpty: true,
            newBaseId: baseBId,
            persistedBaseId: baseBId,
            baseShares: [.latsUpperBack: 0.6, .chest: 0.4]
        )
        #expect(rows == nil)
    }

    @Test("A base with no shares yields no seed")
    func sr_a4b0b436_ak_sqhh_baseWithNoSharesReturnsNil() {
        let rows = VariationShareSeed.rows(
            isVariation: true,
            currentRowsEmpty: true,
            newBaseId: baseAId,
            persistedBaseId: nil,
            baseShares: [:]
        )
        #expect(rows == nil)
    }
}
