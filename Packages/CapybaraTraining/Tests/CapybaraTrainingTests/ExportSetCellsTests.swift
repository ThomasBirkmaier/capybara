import Foundation
import Testing
@testable import CapybaraTraining

@Suite("ExportSetCells")
struct ExportSetCellsTests {

    /// en_US so decimal/grouping are deterministic regardless of the host locale.
    private let locale = Locale(identifier: "en_US")

    private func context(target: SetTarget = .reps, isLoaded: Bool, unit: UnitSystem = .kg)
        -> ExportSetCells.Context {
        ExportSetCells.Context(target: target, isLoaded: isLoaded, unit: unit, locale: locale)
    }

    // MARK: - planCells

    @Test func sr_bf6387fd_ak_pd7y_loadedSetWithRangeShowsTheSuggestedBand() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 5, rpe: 8),
            range: WeightSuggestion.Range(min: 120, mid: 123.5, max: 127.5),
            context: context(isLoaded: true)
        )
        #expect(cells.reps == "5")
        #expect(cells.weight == "120–127.5 kg")
        #expect(cells.rpe == "8")
    }

    @Test func sr_bf6387fd_ak_pd7y_loadedSetWithAZeroWidthRangeShowsASingleWeight() {
        // Issue #582: a band whose ends round to the same value printed as "40–40 kg".
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 8, rpe: 7.5),
            range: WeightSuggestion.Range(min: 40, mid: 40, max: 40),
            context: context(isLoaded: true)
        )
        #expect(cells.weight == "40 kg")
    }

    @Test func sr_bf6387fd_ak_pd7y_loadedSetWithoutRangeFallsBackToTheManualPlanWeight() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 5, rpe: 8, weight: 100),
            range: nil,
            context: context(isLoaded: true)
        )
        #expect(cells.weight == "100 kg")
    }

    @Test func sr_bf6387fd_ak_pd7y_loadedSetWithNeitherRangeNorManualWeightShowsADash() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 5, rpe: 0),
            range: nil,
            context: context(isLoaded: true)
        )
        #expect(cells.weight == "—")
        #expect(cells.rpe == "—")
    }

    @Test func sr_bf6387fd_ak_pkx6_bodyweightSetShowsBareRepsAndADashWeight() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 8, rpe: 0),
            range: WeightSuggestion.Range(min: 50, mid: 51, max: 52),
            context: context(isLoaded: false)
        )
        #expect(cells.reps == "8")
        #expect(cells.weight == "—")
    }

    @Test func sr_bf6387fd_ak_pkx6_timeTargetShowsTheHoldInTheRepsColumn() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 0, rpe: 0, durationSeconds: 90),
            range: nil,
            context: context(target: .time, isLoaded: false)
        )
        #expect(cells.reps == "1:30")
    }

    @Test func sr_bf6387fd_ak_c0mh_poundsConvertAtTheDisplayBoundary() {
        // 100 kg → 220.4622… lb, rounded to two fraction digits by IOSFormat.weight.
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 5, rpe: 0, weight: 100),
            range: nil,
            context: context(isLoaded: true, unit: .lb)
        )
        #expect(cells.weight == "220.46 lb")
    }

    // MARK: - actualCells

    @Test func sr_bf6387fd_ak_c0mh_actualCellsFormatsRawLoggedValues() {
        let cells = ExportSetCells.actualCells(
            reps: 5, rpe: 8, weight: 100, durationSeconds: nil,
            context: context(isLoaded: true)
        )
        #expect(cells.reps == "5")
        #expect(cells.weight == "100 kg")
        #expect(cells.rpe == "8")
    }

    @Test func sr_bf6387fd_ak_c0mh_actualCellsWithMissingValuesShowDashes() {
        let cells = ExportSetCells.actualCells(
            reps: 5, rpe: nil, weight: nil, durationSeconds: nil,
            context: context(isLoaded: true)
        )
        #expect(cells.weight == "—")
        #expect(cells.rpe == "—")
    }

    @Test func sr_bf6387fd_ak_c0mh_actualCellsForATimeTargetShowsTheHold() {
        let cells = ExportSetCells.actualCells(
            reps: 0, rpe: nil, weight: nil, durationSeconds: 90,
            context: context(target: .time, isLoaded: false)
        )
        #expect(cells.reps == "1:30")
    }

    // MARK: - AMRAP (issue #408)

    @Test func sr_bf6387fd_ak_pkx6_amrapPlanShowsAMRAPInRepsCell() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 5, rpe: 8, isAMRAP: true),
            range: nil,
            context: context(isLoaded: true)
        )
        #expect(cells.reps == "AMRAP")
        #expect(cells.rpe == "8")
    }

    @Test func sr_bf6387fd_ak_pkx6_amrapFlagIgnoredForTimeTarget() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 0, rpe: 0, durationSeconds: 30, isAMRAP: true),
            range: nil,
            context: context(target: .time, isLoaded: false)
        )
        #expect(cells.reps == IOSFormat.hold(30))
    }

    // MARK: - bodyweight + weight (issue #430)

    private func plusContext(target: SetTarget = .reps, unit: UnitSystem = .kg) -> ExportSetCells.Context {
        ExportSetCells.Context(target: target, load: .bodyweightPlus, unit: unit, locale: locale)
    }

    @Test func sr_bf6387fd_ak_pkx6_bodyweightPlusPlanShowsSignedAddedWeight() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 8, rpe: 8, weight: 10),
            range: nil,
            context: plusContext()
        )
        #expect(cells.reps == "8")
        #expect(cells.weight == "+10 kg")
    }

    @Test func sr_bf6387fd_ak_pkx6_bodyweightPlusPlanWithoutWeightShowsBW() {
        let none = ExportSetCells.planCells(plan: SetPlan(reps: 8, rpe: 8), range: nil, context: plusContext())
        let zero = ExportSetCells.planCells(
            plan: SetPlan(reps: 8, rpe: 8, weight: 0), range: nil, context: plusContext()
        )
        #expect(none.weight == "BW")
        #expect(zero.weight == "BW")
    }

    @Test func sr_bf6387fd_ak_pkx6_bodyweightPlusActualShowsSignedAddedWeightOrBW() {
        let weighted = ExportSetCells.actualCells(
            reps: 8, rpe: 8, weight: 10, durationSeconds: nil, context: plusContext()
        )
        let bodyweightOnly = ExportSetCells.actualCells(
            reps: 8, rpe: 8, weight: 0, durationSeconds: nil, context: plusContext()
        )
        #expect(weighted.weight == "+10 kg")
        #expect(bodyweightOnly.weight == "BW")
    }

    @Test func sr_bf6387fd_ak_c0mh_bodyweightPlusInPoundsConverts() {
        let cells = ExportSetCells.planCells(
            plan: SetPlan(reps: 8, rpe: 8, weight: 10), range: nil, context: plusContext(unit: .lb)
        )
        #expect(cells.weight == "+22.05 lb")
    }

    @Test func sr_bf6387fd_ak_pd7y_isLoadedConvenienceInitMapsToLoadedOrBodyweight() {
        #expect(context(isLoaded: true).load == .loaded)
        #expect(context(isLoaded: false).load == .bodyweight)
        #expect(!plusContext().isLoaded)
    }
}
