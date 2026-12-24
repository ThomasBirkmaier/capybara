import Foundation
import SwiftData

/// Issue #1062: a week no longer scales all its rides. This one-time pass adds each week's
/// percentage (`TrainingCycle.rideScalePercent`) to the own percentage of every library ride of
/// that week, within −20…+10 as `TrainingDay.effectiveRidePlanPercent`
/// always limited the sum, and clears the week's. Every ride keeps the watts it had.
///
/// A started ride takes the sum too: its resolved watts stay, and a discarded start resolves again
/// at the same percentage. A ridden ride takes it as well (issue #1111): its watts and result stay,
/// and a repeated block reads from it how hard the week was planned. A ride in watts never took
/// the week's percentage.
nonisolated public enum RideWeekScaleFold {

    /// Folds every week. Returns `true` when the pass ran to completion (including "nothing to
    /// change") so the caller may stamp its write-once flag; `false` when the fetch or the save
    /// threw. Safe to repeat: a folded week holds no percentage any more.
    @MainActor
    @discardableResult
    public static func run(context: ModelContext) -> Bool {
        guard let cycles = try? context.fetch(FetchDescriptor<TrainingCycle>()) else { return false }
        var changed = false
        for cycle in cycles where fold(cycle) {
            changed = true
        }
        guard changed else { return true }
        do {
            try context.saveChangesOrThrow()
            return true
        } catch {
            // Nothing half-done stays pending for a later, unrelated save.
            context.rollback()
            return false
        }
    }

    /// Folds one week; whether anything changed.
    @MainActor
    static func fold(_ cycle: TrainingCycle) -> Bool {
        guard let week = cycle.rideScalePercent else { return false }
        for day in cycle.days where day.isCycling && day.rideTemplateId != nil {
            let sum = InterchangeRidePlan.clampedPercent((day.ridePlanPercent ?? 0) + week)
            day.ridePlanPercent = sum == 0 ? nil : sum
        }
        cycle.rideScalePercent = nil
        return true
    }
}
