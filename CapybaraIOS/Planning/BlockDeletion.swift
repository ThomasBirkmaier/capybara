import SwiftData
import CapybaraTraining

extension AppRouter {
    /// Review L45 (issue #898): the one way a block is deleted, from its own screen or from a
    /// list. Its cycles, days and logged sets go with it (cascade); the athlete's 1RM history
    /// stays (`StrengthSnapshot` has no block relation). The Plan stack is popped to just below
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
