import SwiftUI
import SwiftData
import CapybaraTraining

/// One closed block under "Earlier blocks" on the Plan tab (issue #515, the former History
/// detail): the same cycle/day sections as the running block, read-only; tapping a day opens its
/// training log read-only. "Reopen" makes it an open block again; "Repeat block" (#412) creates a
/// new block from it. "Block review" on top opens
/// its review (issue #521).
struct EarlierBlockScreen: View {
    let blockID: UUID

    @Query private var blocks: [TrainingBlock]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync
    @State private var showReopenConfirmation = false
    @State private var showDeleteConfirmation = false
    @State private var showRepeat = false
    /// The block "Repeat block" created; opened once its form has gone (a push during the
    /// dismissal can land at the wrong depth).
    @State private var repeatedID: UUID?

    private var block: TrainingBlock? { blocks.first { $0.id == blockID } }

    var body: some View {
        List {
            if let block {
                // Issue #521: the block's review on top.
                Section {
                    Button {
                        router.showBlockReview(block.id)
                    } label: {
                        Label("Block review", systemImage: "rosette")
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.accentText)
                            .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .capyListRow()
                    // Issue #412: a new block from this one, this one left as it is.
                    Button {
                        showRepeat = true
                    } label: {
                        Label("Repeat block", systemImage: "arrow.clockwise")
                            .font(.capyLabel)
                            .foregroundStyle(CapyTheme.accentText)
                            .frame(maxWidth: .infinity, minHeight: CapyTheme.minTarget, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .capyListRow()
                }
                // A closed block is pure viewing: readOnly blocks every mutation inside the opened
                // session itself (finished or not) — reopen the block to log again.
                BlockDaysList(block: block, readOnly: true)
            }
        }
        .textCase(nil)
        .capyListBackground()
        .navigationTitle(block.map { $0.name.isEmpty ? String(localized: "Block") : $0.name }
            ?? String(localized: "Block"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // In the menu, not the bar: with the report and statistics buttons a fourth item
            // left no room for the block's name.
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    showReopenConfirmation = true
                } label: {
                    Label("Reopen", systemImage: "arrow.uturn.backward")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Delete block", systemImage: "trash")
                }
            }
        }
        .confirmationDialog(
            "Reopen block?",
            isPresented: $showReopenConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reopen block") { reopen() }
        } message: {
            Text("It opens again for planning and training. The running block is always the one that started last.")
        }
        .confirmationDialog(
            "Delete “\(block?.name ?? "")”?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete block", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                delete()
            }
        } message: {
            Text("""
                All weeks, days and logged sets of this block are deleted. \
                This can't be undone. Your 1RM history is kept.
                """)
        }
        .sheet(
            isPresented: $showRepeat,
            onDismiss: {
                if let repeatedID { router.openPlanningBlock(repeatedID) }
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
        .blockStatisticsToolbar(blockID: block?.id)
        .historyBlockReportExportToolbar(blockID: block?.id)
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

    /// Deletes the block (cascade) and pops the whole Plan stack back to the list — the block
    /// may sit under a pushed statistics or session screen, and none may outlive it.
    private func delete() {
        guard let block else { return }
        router.delete(block, context: modelContext, calendarSync: calendarSync)
    }
}
