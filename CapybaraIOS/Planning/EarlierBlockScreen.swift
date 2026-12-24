import SwiftUI
import SwiftData
import CapybaraTraining

/// One closed block under "Earlier blocks" on the Plan tab (issue #515, the former History
/// detail): the same cycle/day sections as the running block, read-only; tapping a day opens its
/// training log read-only; each day's row shows what the session achieved. The screen starts with
/// the weeks: "Block review" (issue #521, pushed as a page since #1015), "Repeat block" (#412),
/// "Reopen" and "Delete block" all sit in the More menu (issue #985), and the week headers carry
/// the dates.
struct EarlierBlockScreen: View {
    let blockID: UUID

    @Query private var blocks: [TrainingBlock]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @State private var showReopenConfirmation = false
    @State private var blockToDelete: TrainingBlock?
    @State private var showRepeat = false
    /// The block "Repeat block" created; opened once its form has gone (a push during the
    /// dismissal can land at the wrong depth).
    @State private var repeatedID: UUID?

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }

    @Query(sort: \Exercise.sortOrder) private var allMetrics: [Exercise]
    @Query private var allPhysiology: [StrengthSnapshot]
    /// The athlete's curves (issue #734), as for the session summary.
    @Environment(\.loadCurves) private var loadCurves
    var prefs = WeightUnitPreference()
    /// What each trained strength session achieved, worked out when the screen appears.
    @State private var results: [UUID: EarlierBlockSessions.Result] = [:]

    var body: some View {
        // Issue #1034: cards on the ground like the running block's page, not a system list.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: CapyTheme.sectionGap) {
                if let block {
                    // A closed block is pure viewing: readOnly blocks every mutation inside the
                    // opened session itself (finished or not) — reopen the block to log again.
                    BlockDaysList(block: block, readOnly: true, results: results)
                }
            }
            .padding(.horizontal, CapyTheme.screenMargin)
            .padding(.top, CapyTheme.space16)
            .padding(.bottom, CapyTheme.sectionGap)
        }
        .background(CapyTheme.background)
        .navigationTitle(block.map { $0.name.isEmpty ? String(localized: "Block") : $0.name }
            ?? String(localized: "Block"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // In the menu, not the bar: beside the report button more items left no room for the
            // block's name, and as buttons above the weeks they took a screenful (issue #985).
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let block { menuItems(block) }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .disabled(block == nil)
                .confirmationDialog(
                    "Reopen block?",
                    isPresented: $showReopenConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("Reopen block") { reopen() }
                } message: {
                    Text("You can plan and train it again; the running block stays the one that started last.")
                }
                .blockDeleteQuestion(block, pending: $blockToDelete)
            }
        }
        .sheet(
            isPresented: $showRepeat,
            onDismiss: {
                // Review CR19: under the coached athlete, as every other way.
                if let repeatedID {
                    let athlete = block?.profile?.isCoachedAthlete == true ? block?.profile?.id : nil
                    router.openPlanningBlock(repeatedID, coachedAthleteID: athlete)
                }
                repeatedID = nil
            },
            content: {
                if let block {
                    BlockFormSheet(block: nil, repeating: block) { created in
                        repeatedID = created.id
                    }
                }
            }
        )
        // Again on every appearance: a session opened from here may have been reopened.
        .task { refreshResults() }
        .historyBlockReportExportToolbar(blockID: block?.id)
    }

    private func refreshResults() {
        guard let block else { return }
        // The block's athlete's 1RM history only, as the session summary reads it.
        let profileID = block.profile?.id
        results = EarlierBlockSessions.results(
            for: block, allMetrics: allMetrics,
            snapshots: allPhysiology.filter { $0.profile?.id == profileID },
            increment: prefs.effectiveStepKg, oneRMIncrement: prefs.oneRMIncrementKg,
            curves: loadCurves
        )
    }

    /// Clears the pinned-closed flag only — day statuses and `isPlanningFinished` stay intact (a
    /// completed day stays completed). Where the block lands is `PlanOverview`'s call: running if
    /// it started last, a draft if its first day lies ahead, else an open earlier block.
    private func reopen() {
        guard let block else { return }
        block.isClosed = false
        modelContext.saveChanges()
        dismiss()
    }

    /// The ⋯ menu: the block's review, a new block from it, back to open, delete.
    @ViewBuilder
    private func menuItems(_ block: TrainingBlock) -> some View {
        Button {
            // Issue #1015: a page above this one, not a sheet; Back leads to the weeks.
            router.planningPath.append(.blockOverview(block.id))
        } label: {
            Label("Block review", systemImage: "rosette")
        }
        // Issue #412: a new block from this one, this one left as it is.
        Button {
            showRepeat = true
        } label: {
            Label("Repeat block", systemImage: "arrow.clockwise")
        }
        Button {
            showReopenConfirmation = true
        } label: {
            Label("Reopen", systemImage: "arrow.uturn.backward")
        }
        Button(role: .destructive) {
            blockToDelete = block
        } label: {
            Label("Delete block", systemImage: "trash")
        }
    }
}
