import SwiftUI
import SwiftData
import CapybaraTraining

extension View {
    /// Adds the planner's **Export** toolbar entry: a menu offering the two PDF flavors —
    /// "Blank form" (one printable sheet per week with the plan and empty fields per set, issue
    /// #582) and "Filled overview" (the same sheets with the logged values filled in, #604), both
    /// usable regardless of the block's state — each rendering a paginated A4 PDF on the explicit
    /// tap only, nothing pre-rendered, handed to the system share sheet (save to Files, AirDrop,
    /// print, …). A thin wrapper over the
    /// shared `BlockExportToolbar` modifier (#312), so `PlanBlockScreen` stays a one-liner.
    func blockPlanExportToolbar(blockID: UUID?) -> some View {
        modifier(BlockExportToolbar(blockID: blockID, menuLabel: "Export plan"))
    }

    /// Adds the History block screen's **Export report** toolbar entry: a menu offering the same
    /// two flavors as the planner's export — "Blank form" and "Filled
    /// overview" — both usable regardless of the block's state, each rendering a paginated A4 PDF
    /// on the explicit tap only and handing the file to the system share sheet (save to Files,
    /// AirDrop, print, …). Mirrors `blockPlanExportToolbar` over the same shared modifier (#312),
    /// so `EarlierBlockScreen` stays a one-liner.
    func historyBlockReportExportToolbar(blockID: UUID?) -> some View {
        modifier(BlockExportToolbar(blockID: blockID, menuLabel: "Export report"))
    }
}

/// The mechanics shared by both block-export entry points above (#312 — this used to be two
/// ~90-line byte-identical copies, `BlockPlanExportToolbar` and `BlockReportExportToolbar`,
/// differing only in the menu label). `menuLabel` is the one thing that varies.
///
/// Renders on the explicit tap only. The inputs are fetched one-shot right here — deliberately
/// no always-on `@Query`, so neither host screen observes the whole exercise/snapshot tables for
/// a button that may never be pressed. Same suggestion inputs as the plan cards (`PlanDayScreen`):
/// every exercise metric, and the snapshots of the block's own profile only. `mode` picks the
/// assembler; both build the same weekly sheets (`WeekSheetRows`, issue #604) — blank form keeps
/// the plain `pdfFileName(for:)` naming, filled overview appends " Report".
///
/// The render itself (`BlockPDFRenderer.render`) is `async` and cooperatively yields while it
/// runs, so it no longer freezes the UI for the several seconds a large block's row-by-row
/// `ImageRenderer` pass can take. `isExporting` is flipped synchronously in the button action —
/// before the `Task` is even spun up — so a rapid re-tap can never queue a second render; the
/// menu label swaps to a `ProgressView` for the duration.
struct BlockExportToolbar: ViewModifier {
    let blockID: UUID?
    let menuLabel: LocalizedStringKey
    /// Issue #513: nil draws the export menu; a number hands the trigger to the training
    /// session's share menu (`trainingShareMenu`), which bumps it to render the filled overview.
    var request: Int?
    /// Reports the render's start and end to a share menu that drives this modifier through
    /// `request`, so it can show its own busy state in place of the spinner drawn here.
    var onBusyChange: ((Bool) -> Void)?

    init(
        blockID: UUID?, menuLabel: LocalizedStringKey, request: Int? = nil,
        onBusyChange: ((Bool) -> Void)? = nil
    ) {
        self.blockID = blockID
        self.menuLabel = menuLabel
        self.request = request
        self.onBusyChange = onBusyChange
    }

    @Environment(\.modelContext) private var modelContext
    var prefs = WeightUnitPreference()

    @State private var exportedPDF: ExportedPDF?
    @State private var exportFailed = false
    @State private var isExporting = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                if request == nil {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button {
                                startExport(mode: .blankForm)
                            } label: {
                                Text("Blank form")
                            }
                            Button {
                                startExport(mode: .filledOverview)
                            } label: {
                                Text("Filled overview")
                            }
                        } label: {
                            if isExporting {
                                // The spinner replaces the Label's text, so re-attach the name: the
                                // control stays focusable while disabled, and VoiceOver would
                                // otherwise announce a nameless progress indicator for the several
                                // seconds a large export runs.
                                ProgressView()
                                    .accessibilityLabel(menuLabel)
                            } else {
                                Label(menuLabel, systemImage: "square.and.arrow.up")
                            }
                        }
                        .disabled(blockID == nil || isExporting)
                    }
                }
            }
            .onChange(of: request) {
                if blockID != nil { startExport(mode: .filledOverview) }
            }
            .sheet(item: $exportedPDF) { pdf in
                ShareSheet(activityItems: [pdf.url])
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea(edges: .bottom)
            }
            .alert("Export failed", isPresented: $exportFailed) {
                Button("Close", role: .cancel) {}
            } message: {
                Text("The PDF could not be created.")
            }
    }

    /// Flips `isExporting` before the `Task` is even created, so the disabled state is in effect
    /// the instant the button is tapped — no gap where a second tap could slip through and queue
    /// a second render.
    private func startExport(mode: BlockExportKind) {
        guard !isExporting else { return }
        isExporting = true
        onBusyChange?(true)
        Task {
            await export(mode: mode)
            isExporting = false
            onBusyChange?(false)
        }
    }

    private func export(mode: BlockExportKind) async {
        guard let blockID,
              let block = fetchAll(TrainingBlock.self).first(where: { $0.id == blockID })
        else {
            exportFailed = true
            return
        }
        let allMetrics = fetchAll(Exercise.self).sorted { $0.sortOrder < $1.sortOrder }
        let snapshots = fetchAll(StrengthSnapshot.self).filter { $0.profile?.id == block.profile?.id }
        let document: WeekSheetDocument
        let fileName: String
        switch mode {
        case .blankForm:
            document = BlockPlanExportContent.document(
                for: block, allMetrics: allMetrics, snapshots: snapshots,
                unit: prefs.unit, stepKg: prefs.effectiveStepKg
            )
            fileName = BlockPDFRenderer.pdfFileName(for: document.title)
        case .filledOverview:
            document = BlockReportExportContent.document(
                for: block, allMetrics: allMetrics, snapshots: snapshots,
                unit: prefs.unit, stepKg: prefs.effectiveStepKg
            )
            fileName = BlockPDFRenderer.pdfFileName(for: document.title + " " + String(localized: "Report"))
        }
        let kind = document.kind
        // Issue #751: the sheets carry the color the block's athlete picked.
        let accent = block.profile?.exportAccent ?? .purple
        do {
            let url = try await BlockPDFRenderer.render(
                rows: WeekSheetRows.rows(for: document, accent: accent), fileName: fileName,
                documentTitle: document.title, layout: WeekSheetRows.layout,
                footer: { page, pageCount in
                    WeekSheetRows.footer(kind: kind, page: page, pageCount: pageCount, accent: accent)
                }
            )
            exportedPDF = ExportedPDF(url: url)
        } catch {
            exportFailed = true
        }
    }

    private func fetchAll<Model: PersistentModel>(_ type: Model.Type) -> [Model] {
        (try? modelContext.fetch(FetchDescriptor<Model>())) ?? []
    }
}
