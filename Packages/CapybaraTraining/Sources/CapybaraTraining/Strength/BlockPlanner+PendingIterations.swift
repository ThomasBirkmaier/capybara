import Foundation
import SwiftData

/// Weeks not rolled out yet (#499): a cycle whose `iterations` were never (fully) materialized.
@MainActor
extension BlockPlanner {
    /// How many of `cycle`'s repetitions don't exist as generated cycles yet.
    static func missingIterations(of cycle: TrainingCycle, in block: TrainingBlock) -> Int {
        guard canMaterialize(cycle) else { return 0 }
        return max(0, cycle.iterations - 1 - generatedCycles(of: cycle, in: block).count)
    }

    /// Cycles whose `iterations` were not (fully) rolled out. A block finished like this would
    /// silently train only the existing weeks and then move to History (issue #499). Only the
    /// LAST authored cycle counts: "Add cycle" copies the previous cycle's `iterations` into every
    /// hand-added week, so an earlier authored cycle's count means nothing, and rolling it out
    /// would also put new weeks on the dates of the authored weeks after it.
    public static func cyclesWithPendingIterations(in block: TrainingBlock) -> [TrainingCycle] {
        guard let last = block.sortedCycles.last(where: { $0.generatedFromCycleId == nil }) else { return [] }
        return missingIterations(of: last, in: block) > 0 ? [last] : []
    }

    /// How many weeks `expandPendingIterations` would add.
    public static func pendingIterationCount(in block: TrainingBlock) -> Int {
        cyclesWithPendingIterations(in: block).reduce(0) { $0 + missingIterations(of: $1, in: block) }
    }

    /// Issue #516: whether the week the pending weeks are created from has anything planned yet
    /// (an exercise or a ride). Until then "Create weeks" would only copy empty days, so the plan
    /// asks to plan it first.
    public static func pendingWeeksHaveTemplate(in block: TrainingBlock) -> Bool {
        cyclesWithPendingIterations(in: block).contains { cycle in
            templateDays(of: cycle).contains { $0.isCycling || !$0.exercises.isEmpty }
        }
    }

    /// "Create the weeks": materializes every cycle with pending iterations (kept weeks with
    /// training stay as they are, see `materialize`). Returns how many cycles were created.
    @discardableResult
    public static func expandPendingIterations(
        in block: TrainingBlock,
        context: ModelContext,
        calendar: Calendar = .current
    ) -> Int {
        cyclesWithPendingIterations(in: block).reduce(0) { created, cycle in
            created + materialize(cycle, in: block, context: context, calendar: calendar).createdCount
        }
    }

    /// "Only the planned weeks": records the choice by lowering `iterations` to the weeks that
    /// exist, so the plan says what will be trained and the question isn't asked again.
    public static func dropPendingIterations(in block: TrainingBlock, context: ModelContext) {
        let pending = cyclesWithPendingIterations(in: block)
        guard !pending.isEmpty else { return }
        for cycle in pending {
            cycle.iterations = generatedCycles(of: cycle, in: block).count + 1
        }
        context.saveChanges()
    }

}
