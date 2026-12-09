import Foundation

/// Pure step-reorder math for exercise cards (issue #267). The card stack is paged (one
/// near-viewport card + a peek strip), so a free drag-to-position has no meaningful drop target —
/// reordering is instead a repeatable ±1 step within one hold-and-drag gesture: `moved` computes
/// the stepped id order, `apply` re-packs `PlannedExercise.sortOrder` to match it.
nonisolated public enum ExerciseReorder {

    /// Moves `id` by `delta` positions within `order`. `nil` means "nothing changed" — an
    /// unknown id, a no-op step (`delta == 0`), or a step that would leave the bounds (the first
    /// item moving further up, the last item moving further down); callers skip the write in
    /// that case. Written index-safe for a general `delta`, though the gesture that drives this
    /// only ever steps by ±1.
    public static func moved(order: [UUID], id: UUID, by delta: Int) -> [UUID]? {
        guard delta != 0, let index = order.firstIndex(of: id) else { return nil }
        let target = index + delta
        guard order.indices.contains(target) else { return nil }
        var reordered = order
        reordered.remove(at: index)
        reordered.insert(id, at: target)
        return reordered
    }

    /// Re-packs `sortOrder` to `order` (0..<n, contiguous) — the same repack idiom as
    /// `BlockPlanner`'s cycle/day deletes. Exercises not present in `order` keep their existing
    /// `sortOrder` (defensive; every exercise handed to a reorder gesture belongs to the same
    /// day's `sortedExercises`, so this should never trigger in practice).
    public static func apply(order: [UUID], to exercises: [PlannedExercise]) {
        let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (index, id) in order.enumerated() {
            guard let exercise = byID[id] else { continue }
            exercise.sortOrder = index
        }
    }
}
