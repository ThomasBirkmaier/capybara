import Foundation
import Testing
@testable import CapybaraTraining

@Suite("ExportKPILine")
struct ExportKPILineTests {

    /// en_US so decimal/grouping are deterministic regardless of the host locale.
    private let locale = Locale(identifier: "en_US")

    // MARK: - completion

    @Test func sr_a48b56b4_ak_vrf0_completionRendersAWholePercent() {
        let line = ExportKPILine.format(
            completion: 0.87, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(line.completion == "87 %")
    }

    @Test func sr_a48b56b4_ak_vrf0_completionRoundsAtTheBoundary() {
        let down = ExportKPILine.format(
            completion: 0.874, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        let up = ExportKPILine.format(
            completion: 0.876, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(down.completion == "87 %")
        #expect(up.completion == "88 %")
    }

    @Test func sr_a48b56b4_ak_vrf0_nilCompletionShowsADash() {
        let line = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(line.completion == "—")
    }

    // MARK: - extra

    @Test func sr_a48b56b4_ak_z5bj_extraFormatsBothCountsAsPlusBadges() {
        let line = ExportKPILine.format(
            completion: nil, extraExercises: 1, extraSets: 3,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(line.extra == "+1 · +3")
    }

    @Test func sr_a48b56b4_ak_z5bj_extraShowsZeroForNoExtraWork() {
        let line = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(line.extra == "0 · 0")
    }

    @Test func sr_a48b56b4_ak_z5bj_extraMixesZeroAndPositiveCounts() {
        let line = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 2,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(line.extra == "0 · +2")
    }

    // MARK: - reps / rpe (issue #505)

    @Test func sr_a48b56b4_ak_xcxs_repsShowFullSetsOutOfComparedSets() {
        let line = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 12, repsComparedSets: 15, rpeDeviation: nil, locale: locale
        )
        #expect(line.reps == "12/15")
    }

    @Test func sr_a48b56b4_ak_xcxs_rpeShowsSignedPoints() {
        let over = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: 0.5, locale: locale
        )
        let under = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: -0.25, locale: locale
        )
        let even = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: 0.04, locale: locale
        )
        #expect(over.rpe == "+0.5")
        #expect(under.rpe == "\u{2212}0.3")
        #expect(even.rpe == "±0")
    }

    @Test func sr_a48b56b4_ak_xcxs_nothingComparedShowsDashes() {
        let line = ExportKPILine.format(
            completion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, locale: locale
        )
        #expect(line.reps == "—")
        #expect(line.rpe == "—")
    }
}
