import SwiftUI
import SwiftData
import CapybaraTraining

extension AppRouter {
    /// Review L45 (issue #898): the one way a block is deleted, from its own screen or from a
    /// list. Its cycles, days and logged sets go with it (cascade); the athlete's 1RM history
    /// and the rides from the Ride tab stay (`BlockPlanner.deleteBlock`). The Plan stack is popped to just below
    /// the block's screen when it is open there, and left alone otherwise, so a list the block
    /// was deleted from stays. A stopwatch on one of its days self-heals (`StaleWorkoutSession`).
    /// The days' calendar entries go with it, as a deleted session's do (#569).
    func delete(_ block: TrainingBlock, context: ModelContext, calendarSync: CalendarSync) {
        if let index = planningPath.firstIndex(where: { $0 == .block(block.id) || $0 == .earlierBlock(block.id) }) {
            planningPath.removeSubrange(index...)
        }
        let events = BlockPlanner.deleteBlock(block, context: context)
        events.forEach { calendarSync.removeEvent(identifier: $0) }
    }
}

extension View {
    /// "Delete “…”?" for `block`, asked while `pending` holds it. Goes on the control that asked: the
    /// ⋯ menu or the block's row (issue #1098). Names the training that goes (issue #1114);
    /// confirming deletes the block.
    func blockDeleteQuestion(_ block: TrainingBlock?, pending: Binding<TrainingBlock?>) -> some View {
        modifier(BlockDeleteQuestion(block: block, pending: pending))
    }
}

private struct BlockDeleteQuestion: ViewModifier {
    let block: TrainingBlock?
    @Binding var pending: TrainingBlock?

    @Environment(\.modelContext) private var modelContext
    @Environment(AppRouter.self) private var router
    @Environment(CalendarSync.self) private var calendarSync

    func body(content: Content) -> some View {
        content.confirmationDialog(
            Text("Delete “\(pending?.name ?? "")”?"),
            isPresented: Binding(
                get: { pending != nil && pending?.id == block?.id },
                set: { if !$0 { pending = nil } }
            ),
            titleVisibility: .visible,
            presenting: pending
        ) { block in
            Button("Delete block", role: .destructive) {
                CapyHaptics.play(.deleteConfirmed)
                pending = nil
                router.delete(block, context: modelContext, calendarSync: calendarSync)
            }
        } message: { block in
            Text(verbatim: Self.message(for: block))
        }
    }

    /// One sentence: what goes for good, and that rides from the Ride tab stay where there are any.
    private static func message(for block: TrainingBlock) -> String {
        let loss = BlockPlanner.deletionLoss(of: block)
        let keepsRides = !RideTabStart.ridesToKeep(of: block).isEmpty
        let sets = CountText.loggedSets(loss.sets)
        let rides = CountText.rides(loss.rides)
        let gone = switch (loss.sets, loss.rides) {
        case (0, 0): String(localized: "Its weeks and days go for good")
        case (1, 0): String(localized: "\(sets) goes for good")
        case (_, 0): String(localized: "\(sets) go for good")
        case (0, 1): String(localized: "\(rides) goes for good")
        case (0, _): String(localized: "\(rides) go for good")
        case (_, _): String(localized: "\(sets) and \(rides) go for good")
        }
        return keepsRides
            ? String(localized: "\(gone); rides from the Ride tab stay.")
            : String(localized: "\(gone); the 1RMs stay.")
    }
}
