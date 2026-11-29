import Testing
@testable import CapybaraTraining

/// `FirstLaunchSeedGate`: the fail-closed decision behind first-launch seeding. A throwing fetch
/// (nil) and any positive count both refuse to seed; only a confirmed zero seeds.
@Suite("FirstLaunchSeedGate")
struct FirstLaunchSeedGateTests {

    @Test("An unknown count (the fetch threw) refuses to seed")
    func sr_117007b9_ak_yxcz_unknownCountRefuses() {
        #expect(!FirstLaunchSeedGate.shouldSeed(existingCount: nil))
    }

    @Test("A confirmed zero seeds")
    func sr_117007b9_ak_yxcz_confirmedZeroSeeds() {
        #expect(FirstLaunchSeedGate.shouldSeed(existingCount: 0))
    }

    @Test("Any positive count refuses to seed", arguments: [1, 7])
    func sr_117007b9_ak_yxcz_positiveCountRefuses(count: Int) {
        #expect(!FirstLaunchSeedGate.shouldSeed(existingCount: count))
    }
}
