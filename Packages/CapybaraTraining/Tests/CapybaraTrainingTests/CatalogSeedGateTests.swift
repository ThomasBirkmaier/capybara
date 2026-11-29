import Testing
@testable import CapybaraTraining

/// `CatalogSeedGate`: the fail-closed decision behind `ExerciseCatalog.seedDefaults`'s two
/// identity-resolving fetches (issue #337). Both must succeed before the seed may proceed —
/// either one throwing must refuse the whole seed, not just its own side.
@Suite("CatalogSeedGate")
struct CatalogSeedGateTests {

    @Test("Both fetches succeeding seeds")
    func sr_117007b9_ak_hkx3_bothSucceedSeeds() {
        #expect(CatalogSeedGate.shouldSeed(metricsFetchSucceeded: true, categoriesFetchSucceeded: true))
    }

    @Test("A throwing metrics fetch refuses to seed, even if categories succeeded")
    func sr_117007b9_ak_hkx3_metricsFailureRefuses() {
        #expect(!CatalogSeedGate.shouldSeed(metricsFetchSucceeded: false, categoriesFetchSucceeded: true))
    }

    @Test("A throwing categories fetch refuses to seed, even if metrics succeeded")
    func sr_117007b9_ak_hkx3_categoriesFailureRefuses() {
        #expect(!CatalogSeedGate.shouldSeed(metricsFetchSucceeded: true, categoriesFetchSucceeded: false))
    }

    @Test("Both fetches throwing refuses to seed")
    func sr_117007b9_ak_hkx3_bothFailRefuses() {
        #expect(!CatalogSeedGate.shouldSeed(metricsFetchSucceeded: false, categoriesFetchSucceeded: false))
    }
}
