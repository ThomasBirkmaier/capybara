import Testing
@testable import CapybaraTraining

/// The day's form as a button beside Start and its sheet (issue #999).
struct DailyFormControlsTests {
    @Test("A neutral form reads ±0 % and is not marked")
    func sr_820e55cc0c21_ak_q36n_neutralButton() {
        let state = DailyFormButtonState(DailyScaling())
        #expect(state.overallPercent == 0)
        #expect(!state.isChanged)
        #expect(!state.hasSingleChange)
    }

    @Test("All values at −3 % read −3 % and are marked without the dot")
    func sr_820e55cc0c21_ak_y5bp_overallChange() {
        let state = DailyFormButtonState(DailyScaling(overallPercent: -3))
        #expect(state.overallPercent == -3)
        #expect(state.isChanged)
        #expect(!state.hasSingleChange)
    }

    @Test("A changed FTP alone marks the button with the dot while all values read ±0 %")
    func sr_820e55cc0c21_ak_jmys_singleChange() {
        var scaling = DailyScaling()
        scaling.setPercent(2, for: .threshold)
        let state = DailyFormButtonState(scaling)
        #expect(state.overallPercent == 0)
        #expect(state.isChanged)
        #expect(state.hasSingleChange)
        // Every single value counts, not only FTP.
        for reference in PowerProfile.Reference.allCases {
            var other = DailyScaling()
            other.setPercent(-1, for: reference)
            #expect(DailyFormButtonState(other).hasSingleChange)
        }
    }

    @Test("The sheet lists all values, the main value, the other used ones, then the unused")
    func sr_820e55cc0c21_ak_tv86_rowOrder() {
        let template = RideTemplate(
            id: "x", name: "x", category: .custom,
            segments: [
                .init("Warm-up", seconds: 600, power: RelativePowerTarget(.threshold, 50, 60)),
                .init("Work", seconds: 1200, power: RelativePowerTarget(.threshold, 88, 93)),
                .init("Opener", seconds: 60, power: RelativePowerTarget(.map, 100, 105)),
                .init("Cool-down", seconds: 300, mode: .free)
            ]
        )
        #expect(DailyFormRows.rows(for: template) == [
            .all,
            .reference(.threshold, isMain: true),
            .reference(.map, isMain: false),
            .reference(.anaerobic, isMain: false),
            .reference(.sprint, isMain: false)
        ])
        // A sprint ride puts sprint second, and its used FTP warm-up before the unused values.
        let sprint = RideTemplate(
            id: "s", name: "s", category: .custom,
            segments: [
                .init("Warm-up", seconds: 600, power: RelativePowerTarget(.threshold, 50, 60)),
                .init("Sprint", seconds: 600, power: RelativePowerTarget(.sprint, 90, 100))
            ]
        )
        #expect(DailyFormRows.rows(for: sprint) == [
            .all,
            .reference(.sprint, isMain: true),
            .reference(.threshold, isMain: false),
            .reference(.map, isMain: false),
            .reference(.anaerobic, isMain: false)
        ])
    }

    @Test("A ride written in watts lists all values only")
    func sr_820e55cc0c21_ak_ww3n_wattsRide() {
        #expect(DailyFormRows.rows(for: nil) == [.all])
        let free = RideTemplate(
            id: "f", name: "f", category: .custom, segments: [.init("Free", seconds: 600, mode: .free)]
        )
        #expect(DailyFormRows.rows(for: free) == [.all])
    }

    @Test("Reset sets every value to 0 %; a neutral form offers no reset")
    func sr_820e55cc0c21_ak_qf7m_reset() {
        var scaling = DailyScaling(
            overallPercent: 4, sprintPercent: -2, anaerobicPercent: 3, mapPercent: -10, thresholdPercent: 1
        )
        #expect(DailyFormButtonState(scaling).isChanged)
        scaling.reset()
        #expect(scaling == DailyScaling())
        #expect(scaling.isNeutral)
        // The sheet offers Reset only while the button is marked.
        #expect(!DailyFormButtonState(scaling).isChanged)
    }
}
