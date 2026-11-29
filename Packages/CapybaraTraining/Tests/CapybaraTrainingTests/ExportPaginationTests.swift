import Testing
@testable import CapybaraTraining

@Suite("ExportPagination")
struct ExportPaginationTests {

    /// Content height 100, spacing 10 — small numbers keep the expected offsets readable.
    private func paginate(_ items: [ExportPagination.Item]) -> [[ExportPagination.Placement]] {
        ExportPagination.paginate(items: items, pageHeight: 100, spacing: 10)
    }

    private func item(_ height: Double, keepWithNext: Bool = false) -> ExportPagination.Item {
        ExportPagination.Item(height: height, keepWithNext: keepWithNext)
    }

    /// A row carrying its own `spacingBefore` override — e.g. a `.tight` set row — optionally
    /// still `keepWithNext` (a tight-spaced header glued to what follows).
    private func tightItem(
        _ height: Double, spacingBefore: Double, keepWithNext: Bool = false
    ) -> ExportPagination.Item {
        ExportPagination.Item(height: height, keepWithNext: keepWithNext, spacingBefore: spacingBefore)
    }

    private func place(_ index: Int, _ y: Double) -> ExportPagination.Placement {
        ExportPagination.Placement(index: index, y: y)
    }

    @Test func sr_2ea921bb_ak_fdpy_rowsFlowDownOnePageWithSpacing() {
        // 30 + 10 + 30 + 10 + 20 fills the 100pt page to the last point — an exact fit stays.
        let pages = paginate([item(30), item(30), item(20)])
        #expect(pages == [[place(0, 0), place(1, 40), place(2, 80)]])
    }

    @Test func sr_2ea921bb_ak_fdpy_overflowStartsANewPageAtOffsetZero() {
        let pages = paginate([item(60), item(60)])
        #expect(pages == [[place(0, 0)], [place(1, 0)]])
    }

    @Test func sr_2ea921bb_ak_fdpy_spacingCountsTowardTheBreak() {
        // 50 + 50 alone would fit the 100pt page; the 10pt gap pushes the second row over.
        let pages = paginate([item(50), item(50)])
        #expect(pages == [[place(0, 0)], [place(1, 0)]])
    }

    @Test func sr_2ea921bb_ak_vm80_headerNeverStrandsAtAPageBottom() {
        // The 20pt header itself still fits after the 60pt row, but its glued 30pt follower
        // does not — both move to page two together.
        let pages = paginate([item(60), item(20, keepWithNext: true), item(30)])
        #expect(pages == [
            [place(0, 0)],
            [place(1, 0), place(2, 30)]
        ])
    }

    @Test func sr_2ea921bb_ak_vm80_consecutiveHeadersGlueIntoOneRun() {
        // Cycle header → day header → first exercise: the whole chain moves as one unit.
        let pages = paginate([
            item(50), item(20, keepWithNext: true), item(20, keepWithNext: true), item(30)
        ])
        #expect(pages == [
            [place(0, 0)],
            [place(1, 0), place(2, 30), place(3, 60)]
        ])
    }

    @Test func sr_2ea921bb_ak_vm80_unfittableRunDegradesToTheSingleRow() {
        // Header + 100pt giant can never share a 100pt page — the header stays where it is
        // instead of forcing a pointless break, and the giant gets its own page.
        let pages = paginate([item(40), item(20, keepWithNext: true), item(100)])
        #expect(pages == [
            [place(0, 0), place(1, 50)],
            [place(2, 0)]
        ])
    }

    @Test func sr_2ea921bb_ak_vm80_oversizedRowIsPlacedAloneOnAFreshPage() {
        let pages = paginate([item(150)])
        #expect(pages == [[place(0, 0)]])
    }

    @Test func sr_2ea921bb_ak_vm80_trailingKeepWithNextWithoutFollowerIsHarmless() {
        let pages = paginate([item(90), item(30, keepWithNext: true)])
        #expect(pages == [[place(0, 0)], [place(1, 0)]])
    }

    @Test func sr_2ea921bb_ak_fdpy_emptyInputYieldsNoPages() {
        #expect(paginate([]).isEmpty)
    }

    @Test func sr_2ea921bb_ak_fdpy_spacingBeforeOverridesTheCallsSpacing() {
        // The default 10pt gap would land the second row at 40; its own 2pt override lands it
        // at 32 instead.
        let pages = paginate([item(30), tightItem(20, spacingBefore: 2)])
        #expect(pages == [[place(0, 0), place(1, 32)]])
    }

    @Test func sr_2ea921bb_ak_fdpy_tightSpacingFitsMoreRowsOnOnePage() {
        // Four 20pt rows: at the default 10pt gap only three fit (20+10+20+10+20 = 80, a fourth
        // would push it to 110). At the 2pt tight gap all four fit on one page.
        let pages = paginate([
            item(20), tightItem(20, spacingBefore: 2), tightItem(20, spacingBefore: 2), tightItem(20, spacingBefore: 2)
        ])
        #expect(pages == [[place(0, 0), place(1, 22), place(2, 44), place(3, 66)]])
    }

    @Test func sr_2ea921bb_ak_fdpy_spacingBeforeCountsTowardTheBreak() {
        // 49 + 49 alone would fit the 100pt page; the row's own 3pt override still counts
        // toward the break, pushing the second row to a new page (the tight equivalent of
        // spacingCountsTowardTheBreak).
        let pages = paginate([item(49), tightItem(49, spacingBefore: 3)])
        #expect(pages == [[place(0, 0)], [place(1, 0)]])
    }

    @Test func sr_2ea921bb_ak_vm80_spacingBeforeIsHonoredInsideAKeepWithNextRun() {
        // The header's glued follower carries a 2pt override: the whole run (20 + 2 + 18 = 40)
        // fits after the 50pt row and its own 10pt gap (50 + 10 + 40 = 100). At the default 10pt
        // gap for the glued follower the run would measure 48, pushing the whole chain to page
        // two — the override is what keeps it on page one.
        let pages = paginate([
            item(50), item(20, keepWithNext: true), tightItem(18, spacingBefore: 2)
        ])
        #expect(pages == [[place(0, 0), place(1, 60), place(2, 82)]])
    }

    // MARK: - pageBreakBefore (issue #582)

    private func breakItem(_ height: Double, keepWithNext: Bool = false) -> ExportPagination.Item {
        ExportPagination.Item(height: height, keepWithNext: keepWithNext, pageBreakBefore: true)
    }

    @Test func sr_2ea921bb_ak_jng8_pageBreakBeforeStartsAFreshPageEvenWithRoomLeft() {
        let pages = paginate([item(20), breakItem(20), item(20)])
        #expect(pages == [[place(0, 0)], [place(1, 0), place(2, 30)]])
    }

    @Test func sr_2ea921bb_ak_jng8_pageBreakBeforeOnTheFirstRowAddsNoEmptyPage() {
        let pages = paginate([breakItem(20), item(20)])
        #expect(pages == [[place(0, 0), place(1, 30)]])
    }

    @Test func sr_2ea921bb_ak_jng8_keepWithNextRunStopsAtAPageBreak() {
        // The 30pt header glued to a following break item must not drag the 80pt next-sheet
        // header into its run: it stays on page one after the 50pt row.
        let pages = paginate([item(50), item(30, keepWithNext: true), breakItem(80)])
        #expect(pages == [[place(0, 0), place(1, 60)], [place(2, 0)]])
    }
}
