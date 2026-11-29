import SwiftUI
import CoreGraphics
import CapybaraTraining

/// Generic SwiftUI-rows → paginated-PDF renderer — the shared export foundation (#197's plan
/// export; reused by #198's finished-block report). Content stays a flat list of row views:
/// each row is measured at the page's content width (`ImageRenderer`, layout pass only),
/// `ExportPagination` (package, pure/tested) decides the page breaks, and every placed row is
/// drawn as vector content into a PDF `CGContext` at A4, written to the temporary directory
/// for the share sheet.
enum BlockPDFRenderer {

    /// The gap above a row: `.standard` is the document's normal section rhythm
    /// (`Layout.rowSpacing`), `.tight` is the compact within-exercise gap between set rows
    /// (`Layout.tightRowSpacing`). Rows stay ignorant of the actual point values — `Layout`
    /// is the single place spacing numbers live.
    nonisolated enum RowSpacing {
        case standard
        case tight
    }

    /// One renderable row. `keepWithNext` glues header rows to what follows so a cycle/day
    /// header never strands at a page bottom; `pageBreakBefore` starts the row on a fresh page,
    /// the blank form's one-sheet-per-week rule (issue #582, see `ExportPagination`).
    struct Row {
        let view: AnyView
        let keepWithNext: Bool
        let spacing: RowSpacing
        let pageBreakBefore: Bool

        init(
            keepWithNext: Bool = false, spacing: RowSpacing = .standard, pageBreakBefore: Bool = false,
            @ViewBuilder content: () -> some View
        ) {
            self.view = AnyView(content())
            self.keepWithNext = keepWithNext
            self.spacing = spacing
            self.pageBreakBefore = pageBreakBefore
        }
    }

    /// Page geometry in PDF points — A4 portrait. The bottom inset leaves the footer its own
    /// strip below the content box. A pure config struct (CLAUDE.md convention) — `nonisolated`
    /// so its memberwise default (used as `render`'s default argument, #312) can be constructed
    /// from any context, sync or async.
    nonisolated struct Layout {
        var pageSize = CGSize(width: 595.2, height: 841.8)
        var contentInsets = EdgeInsets(top: 44, leading: 44, bottom: 56, trailing: 44)
        var rowSpacing = 10.0
        /// The compact gap between a `.tight`-spaced row (a set row) and its predecessor,
        /// reading a per-exercise set list as one dense block rather than a loose list.
        var tightRowSpacing = 2.0
        /// Gap between the content box's bottom edge and the footer's top edge.
        var footerGap = 18.0

        var contentWidth: Double { Double(pageSize.width - contentInsets.leading - contentInsets.trailing) }
        var contentHeight: Double { Double(pageSize.height - contentInsets.top - contentInsets.bottom) }
    }

    enum RenderError: Error {
        case contextUnavailable
    }

    /// Prefix for the per-export temp subdirectory, so it's identifiable among other frameworks'
    /// tmp dirs and `sweepStaleExports` can find (and only find) its own leftovers.
    private static let exportDirPrefix = "CapybaraExport-"

    /// Rows processed between each `Task.yield()` in the measure and draw passes below (#312).
    /// Batched rather than per-row: a large block runs to ~4000+ `ImageRenderer` passes, and a
    /// yield every single one would add thousands of scheduling hops for no perceptible benefit.
    /// 32 keeps each uninterrupted stretch of MainActor work well under a frame's worth of time
    /// even for the heaviest rows, while still giving the run loop dozens of chances to service
    /// input/animation during a multi-thousand-row export.
    private static let yieldBatchSize = 32

    /// A fresh, empty temp subdirectory for one shared file — the PDF exports and the FIT export
    /// (issue #445) both write here. A unique subdirectory per export: re-exports never overwrite
    /// a file an earlier share sheet (or an in-flight AirDrop) may still be reading, and
    /// same-named documents can't stomp each other. `sweepStaleExports` removes old ones.
    static func makeExportDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(exportDirPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Renders `rows` into a paginated PDF at `fileName` inside the temporary directory and
    /// returns the file URL. `footer`, when given, is drawn below the content box of every
    /// page with the 1-based page number and the page count.
    ///
    /// `async` for cooperative yielding only (#312) — `ImageRenderer` is MainActor-bound, so this
    /// never hops off the main actor; it periodically calls `Task.yield()` between row batches so
    /// a large block's render (one layout pass per row plus a draw pass per placed row — several
    /// thousand passes worst case) no longer freezes the UI for multiple seconds at a time.
    static func render(
        rows: [Row],
        fileName: String,
        documentTitle: String? = nil,
        layout: Layout = Layout(),
        footer: ((_ page: Int, _ pageCount: Int) -> AnyView)? = nil
    ) async throws -> URL {
        sweepStaleExports()
        let contentWidth = layout.contentWidth
        let contentHeight = layout.contentHeight

        let content = await measureAndPaginate(
            rows: rows, contentWidth: contentWidth, contentHeight: contentHeight, layout: layout
        )

        let url = try makeExportDirectory().appendingPathComponent(fileName)
        var mediaBox = CGRect(origin: .zero, size: layout.pageSize)
        var info: [CFString: Any] = [kCGPDFContextCreator: "Capybara"]
        if let documentTitle {
            info[kCGPDFContextTitle] = documentTitle
        }
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let pdf = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else {
            throw RenderError.contextUnavailable
        }

        await drawPages(content, into: pdf, layout: layout, contentWidth: contentWidth, footer: footer)
        return url
    }

    /// Pass 1's output: every row's kept-around `ImageRenderer` plus which page/offset the pure
    /// paginator placed it at. Bundled into one type so pass 2 (`drawPages`) stays at 5 params.
    private struct MeasuredContent {
        let renderers: [ImageRenderer<AnyView>]
        let pages: [[ExportPagination.Placement]]
    }

    /// Pass 1 — the layout-only measuring sweep, then handing the pure paginator the resulting
    /// heights. Nothing is rasterized here. The renderer instances are kept so the draw pass
    /// (pass 2, `drawPages`) renders exactly the content that was measured. A rowless document
    /// still yields a valid single-page PDF.
    private static func measureAndPaginate(
        rows: [Row], contentWidth: Double, contentHeight: Double, layout: Layout
    ) async -> MeasuredContent {
        var renderers: [ImageRenderer<AnyView>] = []
        renderers.reserveCapacity(rows.count)
        var items: [ExportPagination.Item] = []
        items.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            let rowRenderer = renderer(for: row.view, width: contentWidth)
            renderers.append(rowRenderer)
            let spacingBefore: Double? = row.spacing == .tight ? layout.tightRowSpacing : nil
            items.append(
                ExportPagination.Item(
                    height: measuredHeight(of: rowRenderer),
                    keepWithNext: row.keepWithNext,
                    spacingBefore: spacingBefore,
                    pageBreakBefore: row.pageBreakBefore
                )
            )
            if (index + 1).isMultiple(of: yieldBatchSize) {
                await Task.yield()
            }
        }
        let paginated = ExportPagination.paginate(items: items, pageHeight: contentHeight, spacing: layout.rowSpacing)
        return MeasuredContent(renderers: renderers, pages: paginated.isEmpty ? [[]] : paginated)
    }

    /// Pass 2 — draws every placed row (plus each page's footer, if any) into the already-open
    /// PDF context and closes it.
    private static func drawPages(
        _ content: MeasuredContent, into pdf: CGContext,
        layout: Layout, contentWidth: Double, footer: ((_ page: Int, _ pageCount: Int) -> AnyView)?
    ) async {
        var drawnCount = 0
        for (pageIndex, placements) in content.pages.enumerated() {
            pdf.beginPDFPage(nil)
            for placement in placements {
                draw(
                    content.renderers[placement.index], into: pdf,
                    x: layout.contentInsets.leading,
                    top: layout.contentInsets.top + placement.y,
                    pageHeight: layout.pageSize.height
                )
                drawnCount += 1
                if drawnCount.isMultiple(of: yieldBatchSize) {
                    await Task.yield()
                }
            }
            if let footer {
                let footerRenderer = renderer(
                    for: footer(pageIndex + 1, content.pages.count), width: contentWidth
                )
                draw(
                    footerRenderer, into: pdf,
                    x: layout.contentInsets.leading,
                    top: layout.pageSize.height - layout.contentInsets.bottom + layout.footerGap,
                    pageHeight: layout.pageSize.height
                )
            }
            pdf.endPDFPage()
        }
        pdf.closePDF()
    }

    /// Share-safe file name: `title` stripped of path-hostile characters, `.pdf` appended. The
    /// sanitising itself is the package's pure, tested `ExportFileName.sanitized(_:fallback:)`
    /// (issue #324) — this stays a thin wrapper supplying the one user-facing piece, the
    /// localized fallback title (issue #321).
    static func pdfFileName(for title: String) -> String {
        ExportFileName.sanitized(title, fallback: String(localized: "Training plan")) + ".pdf"
    }

    /// A prior export directory younger than this is left alone — it's the same window a
    /// same-second re-export could plausibly still be read from (AirDrop/Print keep working off
    /// the file after the share sheet itself dismisses), so the sweep only reclaims directories
    /// old enough that any such in-flight consumer has almost certainly finished.
    private static let staleExportAge: TimeInterval = 300

    /// Best-effort cleanup of prior export subdirectories left behind by earlier exports (each
    /// share sheet/AirDrop keeps its own file alive, so nothing removes them at export time —
    /// see `render`'s doc comment). Runs on the *next* export, before the new directory is
    /// created, and only ever touches this app's own `CapybaraExport-*` subdirs older than
    /// `staleExportAge`. Every step is `try?`: a failed sweep must never throw or affect the
    /// export result.
    static func sweepStaleExports() {
        let tmp = FileManager.default.temporaryDirectory
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let now = Date()
        for url in contents where url.lastPathComponent.hasPrefix(exportDirPrefix) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let modified, now.timeIntervalSince(modified) > staleExportAge else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Measuring & drawing

    /// An `ImageRenderer` proposing exactly the content width, so the row lays out (and later
    /// draws) at its natural height.
    private static func renderer(for view: AnyView, width: Double) -> ImageRenderer<AnyView> {
        let renderer = ImageRenderer(
            content: AnyView(view.frame(width: width, alignment: .leading))
        )
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return renderer
    }

    /// The row's laid-out height — `render` hands the size over before anything is drawn, so
    /// skipping the draw callback makes this a pure measuring pass.
    private static func measuredHeight(of renderer: ImageRenderer<AnyView>) -> Double {
        var height = 0.0
        renderer.render { size, _ in height = size.height }
        return height
    }

    /// Draws one row so its top edge lands `top` points below the page's top edge — PDF space
    /// is bottom-left-origin, so the translation flips the offset around the page height.
    private static func draw(
        _ renderer: ImageRenderer<AnyView>, into pdf: CGContext,
        x: Double, top: Double, pageHeight: Double
    ) {
        renderer.render { size, draw in
            pdf.saveGState()
            pdf.translateBy(x: x, y: pageHeight - top - size.height)
            draw(pdf)
            pdf.restoreGState()
        }
    }
}
