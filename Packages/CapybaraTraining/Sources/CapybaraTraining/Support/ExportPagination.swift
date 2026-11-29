import Foundation

/// Splits a vertical run of measured rows into pages — the pure math behind the app shell's
/// PDF export (`BlockPDFRenderer`): the row views are measured in the shell, but which row
/// lands on which page at which offset is decided here so it stays headless-testable.
///
/// Rows flow top-to-bottom with `spacing` between neighbours; a row that would overflow the
/// page starts the next one. `keepWithNext` glues a row (cycle/day headers) to what follows:
/// the whole glued run must fit the remaining space, otherwise it moves to the next page as
/// one unit — no header ever strands at a page bottom. A run too tall for ANY page degrades
/// to the single row's height (breaking early could not make it fit either), and a single row
/// taller than a whole page is placed alone at the top of a fresh page (the renderer clips
/// the overflow). An item's own `spacingBefore`, when set, overrides the call's uniform
/// `spacing` for the gap immediately above that item — e.g. a tighter run of set rows within
/// an otherwise normally-spaced document — without changing `paginate`'s signature. An item
/// flagged `pageBreakBefore` always starts a fresh page (the blank form's one-sheet-per-week
/// rule, issue #582), and a keep-with-next run never reaches across such a break.
nonisolated public enum ExportPagination {

    /// One measured row: its height in page units, the keep-with-next flag, an optional
    /// per-item override for the gap above it (`nil` = use the call's `spacing`), and whether it
    /// must start a new page.
    public struct Item: Equatable, Sendable {
        public let height: Double
        public let keepWithNext: Bool
        public let spacingBefore: Double?
        public let pageBreakBefore: Bool

        public init(
            height: Double, keepWithNext: Bool = false, spacingBefore: Double? = nil,
            pageBreakBefore: Bool = false
        ) {
            self.height = height
            self.keepWithNext = keepWithNext
            self.spacingBefore = spacingBefore
            self.pageBreakBefore = pageBreakBefore
        }
    }

    /// One placed row: the input index plus its y offset from the page's content top.
    public struct Placement: Equatable, Sendable {
        public let index: Int
        public let y: Double

        public init(index: Int, y: Double) {
            self.index = index
            self.y = y
        }
    }

    /// Distributes `items` over pages of `pageHeight` content height. Row order is preserved
    /// and every input index appears exactly once; empty input yields no pages.
    public static func paginate(
        items: [Item], pageHeight: Double, spacing: Double
    ) -> [[Placement]] {
        var pages: [[Placement]] = []
        var current: [Placement] = []
        var cursor = 0.0

        func gap(_ index: Int) -> Double {
            items[index].spacingBefore ?? spacing
        }

        for index in items.indices {
            let extent = requiredExtent(from: index, items: items, spacing: spacing, pageHeight: pageHeight)
            if !current.isEmpty, items[index].pageBreakBefore || cursor + gap(index) + extent > pageHeight {
                pages.append(current)
                current = []
                cursor = 0
            }
            let y = current.isEmpty ? 0 : cursor + gap(index)
            current.append(Placement(index: index, y: y))
            cursor = y + items[index].height
        }
        if !current.isEmpty {
            pages.append(current)
        }
        return pages
    }

    /// The vertical run that must fit together when `index` is placed: the item itself plus —
    /// while rows are flagged `keepWithNext` — each following row and its spacing. A run that
    /// cannot fit even an empty page degrades to the item's own height, since breaking the
    /// page early could not make it fit either.
    private static func requiredExtent(
        from index: Int, items: [Item], spacing: Double, pageHeight: Double
    ) -> Double {
        var extent = items[index].height
        var current = index
        while items[current].keepWithNext, current + 1 < items.count, !items[current + 1].pageBreakBefore {
            let nextIndex = current + 1
            extent += (items[nextIndex].spacingBefore ?? spacing) + items[nextIndex].height
            current = nextIndex
        }
        return extent <= pageHeight ? extent : items[index].height
    }
}
