import SwiftUI
import SwiftData
import CapybaraTraining

/// Issue #499: asks whether to create the weeks a block's cycles repeat (`iterations`) but that
/// were never rolled out ("Create weeks", issue #516). Without it, a block finished in this state trains only
/// its template weeks and then moves to History unnoticed. `onDone` runs after either choice,
/// not on Cancel.
private struct PendingWeeksDialog: ViewModifier {
    @Binding var block: TrainingBlock?
    let onDone: () -> Void

    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Create the remaining weeks?",
            isPresented: Binding(get: { block != nil }, set: { if !$0 { block = nil } }),
            titleVisibility: .visible,
            presenting: block
        ) { block in
            let count = BlockPlanner.pendingIterationCount(in: block)
            Button("Create \(count) weeks") {
                BlockPlanner.expandPendingIterations(in: block, context: modelContext)
                self.block = nil
                onDone()
            }
            Button("Only the planned weeks") {
                BlockPlanner.dropPendingIterations(in: block, context: modelContext)
                self.block = nil
                onDone()
            }
        } message: { block in
            let count = BlockPlanner.pendingIterationCount(in: block)
            Text(
                """
                The block is set to repeat its weeks, but \(count) of them haven't been created \
                yet. Without them it ends after the planned weeks.
                """
            )
        }
    }
}

extension View {
    /// Shows the pending-weeks question while `block` is non-nil (issue #499).
    func pendingWeeksDialog(block: Binding<TrainingBlock?>, onDone: @escaping () -> Void = {}) -> some View {
        modifier(PendingWeeksDialog(block: block, onDone: onDone))
    }
}
