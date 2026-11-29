import Testing
@testable import CapybaraTraining

@Suite("ExportWeekSheet")
struct ExportWeekSheetTests {

    private func cells(_ reps: String, _ weight: String = "—", _ rpe: String = "—") -> ExportSetCells.Cells {
        ExportSetCells.Cells(reps: reps, weight: weight, rpe: rpe)
    }

    // MARK: - groups

    @Test func sr_5805d7c3_ak_zwc0_identicalSetsCollapseIntoOneGroup() {
        let set = cells("6", "75–80 kg", "7")
        #expect(ExportWeekSheet.groups([set, set, set, set]) == [.init(count: 4, cells: set)])
    }

    @Test func sr_5805d7c3_ak_zwc0_singleDoublesAndFoursBecomeThreeGroupsInOrder() {
        let single = cells("1", "87.5–92.5 kg", "8")
        let double = cells("2", "82.5–87.5 kg", "8")
        let four = cells("4", "75–80 kg", "7.5")
        let groups = ExportWeekSheet.groups([single, double, double, four, four, four])
        #expect(groups == [
            .init(count: 1, cells: single), .init(count: 2, cells: double), .init(count: 3, cells: four)
        ])
    }

    @Test func sr_5805d7c3_ak_zwc0_onlyNeighboursMerge() {
        let top = cells("3", "120 kg", "8")
        let backOff = cells("6", "105 kg", "7")
        let groups = ExportWeekSheet.groups([top, backOff, top])
        #expect(groups.map(\.count) == [1, 1, 1])
    }

    @Test func sr_5805d7c3_ak_zwc0_aLongRunSplitsAtTheRowLimit() {
        let set = cells("3", "100 kg", "8")
        let groups = ExportWeekSheet.groups(Array(repeating: set, count: 10))
        #expect(groups == [.init(count: 6, cells: set), .init(count: 4, cells: set)])
        #expect(ExportWeekSheet.groups([set, set, set], maxPerRow: 2).map(\.count) == [2, 1])
    }

    @Test func sr_5805d7c3_ak_zwc0_noSetsYieldNoGroups() {
        #expect(ExportWeekSheet.groups([]).isEmpty)
    }

    // MARK: - planLabel

    @Test func sr_5805d7c3_ak_fwq3_planLabelJoinsWeightAndRPE() {
        let label = ExportWeekSheet.planLabel(for: .init(count: 4, cells: cells("6", "75–80 kg", "7")))
        #expect(label == .init(prescription: "4 × 6", detail: "75–80 kg · RPE 7"))
    }

    @Test func sr_5805d7c3_ak_fwq3_planLabelLeavesOutMissingValues() {
        let noWeight = ExportWeekSheet.planLabel(for: .init(count: 3, cells: cells("0:45", "—", "7")))
        #expect(noWeight == .init(prescription: "3 × 0:45", detail: "RPE 7"))
        let nothing = ExportWeekSheet.planLabel(for: .init(count: 2, cells: cells("8")))
        #expect(nothing.detail.isEmpty)
    }

    @Test func sr_5805d7c3_ak_fwq3_planLabelKeepsAMRAPAndBodyweight() {
        let amrap = ExportWeekSheet.planLabel(for: .init(count: 1, cells: cells("AMRAP", "BW", "9")))
        #expect(amrap == .init(prescription: "1 × AMRAP", detail: "BW · RPE 9"))
    }

    // MARK: - filledSet

    @Test func sr_580f921d_ak_nczz_filledSetDropsOnlyTheUnitSuffix() {
        let loaded = ExportWeekSheet.filledSet(cells("5", "82.5 kg", "7.5"), unitLabel: "kg")
        #expect(loaded == .init(weight: "82.5", effort: "5", rpe: "7.5"))
        let added = ExportWeekSheet.filledSet(cells("8", "+10 kg", "8"), unitLabel: "kg")
        #expect(added.weight == "+10")
        let bodyweight = ExportWeekSheet.filledSet(cells("8", "BW", "8"), unitLabel: "kg")
        #expect(bodyweight == .init(weight: "BW", effort: "8", rpe: "8"))
        let pounds = ExportWeekSheet.filledSet(cells("0:45", "185 lb", "8"), unitLabel: "lb")
        #expect(pounds == .init(weight: "185", effort: "0:45", rpe: "8"))
    }

    /// "—" means "planned set not done" on the report; a logged set without an RPE (or a
    /// non-loaded set's weight) leaves its box empty instead.
    @Test func sr_580f921d_ak_nczz_filledSetLeavesUnrecordedValuesEmpty() {
        let noRPE = ExportWeekSheet.filledSet(cells("6", "—", "—"), unitLabel: "kg")
        #expect(noRPE == .init(weight: "", effort: "6", rpe: ""))
        #expect(noRPE != ExportWeekSheet.notDone)
    }

    // MARK: - fieldValues

    private let done = ExportWeekSheet.FilledSet(weight: "80", effort: "5", rpe: "7")

    @Test func sr_580f921d_ak_nczz_resolvedDayDashesSetsNotDoneAndPadsToThePlan() {
        let values = ExportWeekSheet.fieldValues([done, nil], plannedCount: 4, dayIsResolved: true)
        #expect(values == [done, ExportWeekSheet.notDone, ExportWeekSheet.notDone, ExportWeekSheet.notDone])
    }

    @Test func sr_580f921d_ak_nczz_resolvedDayDropsNotDoneRowsBeyondThePlan() {
        let values = ExportWeekSheet.fieldValues([done, done, done, nil, nil], plannedCount: 2, dayIsResolved: true)
        #expect(values == [done, done, done])
        #expect(ExportWeekSheet.fieldValues([nil, nil], plannedCount: 0, dayIsResolved: true).isEmpty)
    }

    @Test func sr_580f921d_ak_qn80_dayNotTrainedYetKeepsEmptyFieldsAndDropsTrailingOnes() {
        let values = ExportWeekSheet.fieldValues([nil, done, nil, nil], plannedCount: 4, dayIsResolved: false)
        #expect(values == [nil, done])
        #expect(ExportWeekSheet.fieldValues([nil, nil], plannedCount: 2, dayIsResolved: false).isEmpty)
    }

    // MARK: - distribute

    @Test func sr_580f921d_ak_cwb9_distributeFillsTheGroupsInSetOrder() {
        let result = ExportWeekSheet.distribute([1, 2, 3, 4, 5, 6], over: [1, 2, 3])
        #expect(result.grouped == [[1], [2, 3], [4, 5, 6]])
        #expect(result.extra.isEmpty)
    }

    @Test func sr_580f921d_ak_cwb9_distributeLeavesMissingValuesForTheLastFields() {
        let result = ExportWeekSheet.distribute([1, 2], over: [1, 3, 2])
        #expect(result.grouped == [[1], [2], []])
        #expect(result.extra.isEmpty)
    }

    @Test func sr_580f921d_ak_cwb9_distributePutsSetsBeyondThePlanIntoExtraRows() {
        let result = ExportWeekSheet.distribute(Array(1...9), over: [2], maxPerRow: 3)
        #expect(result.grouped == [[1, 2]])
        #expect(result.extra == [[3, 4, 5], [6, 7, 8], [9]])
    }

    @Test func sr_580f921d_ak_cwb9_distributeWithoutAPlanIsAllExtra() {
        let result = ExportWeekSheet.distribute(["a", "b"], over: [])
        #expect(result.grouped.isEmpty)
        #expect(result.extra == [["a", "b"]])
        #expect(ExportWeekSheet.distribute([Int](), over: []).extra.isEmpty)
    }

    // MARK: - columnCount

    @Test func sr_5805d7c3_ak_zwc0_columnCountIsTheLargestGroup() {
        #expect(ExportWeekSheet.columnCount([1, 2, 3, 4, 3]) == 4)
        #expect(ExportWeekSheet.columnCount([]) == 1)
    }

    // MARK: - effortCaption

    @Test func sr_5805d7c3_ak_fwq3_effortCaptionNamesTheSheetsOneKindOrBoth() {
        #expect(ExportWeekSheet.effortCaption(["reps", "reps"]) == "reps")
        #expect(ExportWeekSheet.effortCaption(["time"]) == "time")
        #expect(ExportWeekSheet.effortCaption(["reps", "time", "reps"]) == "reps/time")
        #expect(ExportWeekSheet.effortCaption([]) == "reps")
    }

    // MARK: - dayChunks

    @Test func sr_ff1515d0_ak_rhpt_upToFourDaysShareOneSheet() {
        #expect(ExportWeekSheet.dayChunks(dayCount: 2) == [0..<2])
        #expect(ExportWeekSheet.dayChunks(dayCount: 4) == [0..<4])
    }

    @Test func sr_ff1515d0_ak_rhpt_longerWeeksSplitEvenlyLargerFirst() {
        #expect(ExportWeekSheet.dayChunks(dayCount: 5) == [0..<3, 3..<5])
        #expect(ExportWeekSheet.dayChunks(dayCount: 7) == [0..<4, 4..<7])
        #expect(ExportWeekSheet.dayChunks(dayCount: 9) == [0..<3, 3..<6, 6..<9])
    }

    @Test func sr_ff1515d0_ak_rhpt_noDaysYieldNoSheets() {
        #expect(ExportWeekSheet.dayChunks(dayCount: 0).isEmpty)
    }

    // MARK: - rowHeight

    @Test func sr_ff1515d0_ak_bgsp_rowHeightStaysPreferredWhenEverythingFits() {
        #expect(ExportWeekSheet.rowHeight(rowCount: 14, available: 600, preferred: 23, minimum: 18) == 23)
    }

    @Test func sr_ff1515d0_ak_bgsp_rowHeightShrinksToFit() {
        #expect(ExportWeekSheet.rowHeight(rowCount: 30, available: 600, preferred: 23, minimum: 18) == 20)
    }

    @Test func sr_ff1515d0_ak_bgsp_rowHeightNeverDropsBelowTheMinimum() {
        #expect(ExportWeekSheet.rowHeight(rowCount: 60, available: 600, preferred: 23, minimum: 18) == 18)
    }

    @Test func sr_ff1515d0_ak_bgsp_rowHeightWithoutRowsIsPreferred() {
        #expect(ExportWeekSheet.rowHeight(rowCount: 0, available: 600, preferred: 23, minimum: 18) == 23)
    }

    // MARK: - nameCellFit (issue #760)

    @Test func sr_ff1515d0_ak_r0hp_noteWrapsIntoTheRoomBesideItsSetGroups() {
        // Three rows of 23 pt: name on one line, the note gets its four lines.
        let fit = ExportWeekSheet.nameCellFit(
            nameLinesNeeded: 1, noteLinesNeeded: 6, nameLineHeight: 9, noteLineHeight: 7.2, height: 69
        )
        #expect(fit == ExportWeekSheet.NameCellFit(nameLines: 1, noteLines: 4))
    }

    @Test func sr_ff1515d0_ak_r0hp_noteInOneRowGetsTheLinesThatFit() {
        let fit = ExportWeekSheet.nameCellFit(
            nameLinesNeeded: 1, noteLinesNeeded: 3, nameLineHeight: 9, noteLineHeight: 7.2, height: 23
        )
        #expect(fit == ExportWeekSheet.NameCellFit(nameLines: 1, noteLines: 1))
    }

    @Test func sr_ff1515d0_ak_r0hp_longNameGivesUpItsSecondLineForTheNote() {
        let fit = ExportWeekSheet.nameCellFit(
            nameLinesNeeded: 2, noteLinesNeeded: 1, nameLineHeight: 9, noteLineHeight: 7.2, height: 21
        )
        #expect(fit == ExportWeekSheet.NameCellFit(nameLines: 1, noteLines: 1))
    }

    @Test func sr_ff1515d0_ak_r0hp_nameWithoutNoteKeepsTwoLines() {
        let fit = ExportWeekSheet.nameCellFit(
            nameLinesNeeded: 3, noteLinesNeeded: 0, nameLineHeight: 9, noteLineHeight: 7.2, height: 16
        )
        #expect(fit == ExportWeekSheet.NameCellFit(nameLines: 2, noteLines: 0))
    }

    @Test func sr_ff1515d0_ak_r0hp_squeezedNoteStillShowsOneLine() {
        let fit = ExportWeekSheet.nameCellFit(
            nameLinesNeeded: 1, noteLinesNeeded: 2, nameLineHeight: 9, noteLineHeight: 7.2, height: 14
        )
        #expect(fit.noteLines == 1)
    }

    // MARK: - noteGrowth (issue #760)

    @Test func sr_ff1515d0_ak_r0hp_noteGrowthGivesEveryNoteItsLinesWhenThereIsRoom() {
        #expect(ExportWeekSheet.noteGrowth(missingLines: [2, 0, 1], spare: 100, lineHeight: 7) == [2, 0, 1])
    }

    @Test func sr_ff1515d0_ak_r0hp_noteGrowthSharesScarceRoomRoundRobin() {
        #expect(ExportWeekSheet.noteGrowth(missingLines: [3, 3], spare: 30, lineHeight: 7) == [2, 2])
    }

    @Test func sr_ff1515d0_ak_r0hp_noteGrowthNeverSpendsMoreThanTheSpareRoom() {
        let granted = ExportWeekSheet.noteGrowth(missingLines: [3, 2, 1], spare: 20, lineHeight: 7)
        #expect(Double(granted.reduce(0, +)) * 7 <= 20)
        #expect(ExportWeekSheet.noteGrowth(missingLines: [3], spare: 0, lineHeight: 7) == [0])
    }
}
