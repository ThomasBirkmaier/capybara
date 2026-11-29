import Testing
@testable import CapybaraTraining

/// Issue #486: what a ride was ridden with.
struct RideSettingsTests {
    private let profile = PowerProfile(
        sprintWatts: 900, anaerobicWatts: 450, mapWatts: 320, thresholdWatts: 250, maxHeartRate: 185
    )

    @Test func sr_8c1fe7a5_ak_bvzz_noFrozenValuesShowNothing() {
        #expect(RideSettings.rows(nil).isEmpty)
    }

    @Test func sr_8c1fe7a5_ak_bvzz_rowsListProfileHeartRateAndFormInOrder() {
        let applied = AppliedRideScaling(profile: profile, scaling: DailyScaling(overallPercent: -3, mapPercent: 2))
        let rows = RideSettings.rows(applied)
        let expected: [RideSettings.Row] = [
            .init(item: .reference(.threshold), value: 250),
            .init(item: .reference(.map), value: 320),
            .init(item: .reference(.anaerobic), value: 450),
            .init(item: .reference(.sprint), value: 900),
            .init(item: .maxHeartRate, value: 185),
            .init(item: .form, value: -3),
            .init(item: .referenceForm(.map), value: 2)
        ]
        #expect(rows == expected)
    }

    @Test func sr_8c1fe7a5_ak_bvzz_missingProfileValuesAreLeftOut() {
        let applied = AppliedRideScaling(profile: PowerProfile(thresholdWatts: 240), scaling: DailyScaling())
        let rows = RideSettings.rows(applied)
        let expected: [RideSettings.Row] = [
            .init(item: .reference(.threshold), value: 240),
            .init(item: .form, value: 0)
        ]
        #expect(rows == expected)
    }

    @Test func sr_8c1fe7a5_ak_bvzz_compareMarksDifferences() {
        let newer = AppliedRideScaling(profile: profile, scaling: DailyScaling(overallPercent: 2))
        var olderProfile = profile
        olderProfile.thresholdWatts = 240
        let older = AppliedRideScaling(profile: olderProfile, scaling: DailyScaling())
        let comparison = RideSettings.compare(newer: newer, older: older)
        let ftp = comparison.first { $0.item == .reference(.threshold) }
        let map = comparison.first { $0.item == .reference(.map) }
        let form = comparison.first { $0.item == .form }
        #expect(ftp == RideSettings.Comparison(item: .reference(.threshold), newer: 250, older: 240))
        #expect(ftp?.differs == true)
        #expect(map?.differs == false)
        #expect(form == RideSettings.Comparison(item: .form, newer: 2, older: 0))
    }

    @Test func sr_8c1fe7a5_ak_bvzz_compareWithARideWithoutValuesLeavesItsSideEmpty() {
        let newer = AppliedRideScaling(profile: PowerProfile(thresholdWatts: 250), scaling: DailyScaling())
        let comparison = RideSettings.compare(newer: newer, older: nil)
        let expected: [RideSettings.Comparison] = [
            .init(item: .reference(.threshold), newer: 250, older: nil),
            .init(item: .form, newer: 0, older: nil)
        ]
        #expect(comparison == expected)
    }
}
