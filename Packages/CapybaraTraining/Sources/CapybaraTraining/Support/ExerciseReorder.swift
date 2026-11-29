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

    /// Moves `id` by `delta` steps counted over the VISIBLE list, translating the result back
    /// into the FULL `order` (issue #391): the training stack can render a filtered subset —
    /// fully-logged exercises hidden by `CompletedExerciseVisibility` — while
    /// `PlannedExercise.sortOrder` still spans every exercise on the day. Plain `moved` would step
    /// `id` against its FULL-order neighbor, which may be invisible and silently absorb the drag —
    /// the card appears not to move while `sortOrder` is rewritten underneath it.
    ///
    /// `nil` under the same conditions as `moved` — `delta == 0`, `id` absent from `visible`, or a
    /// step that would leave `visible`'s bounds — except the relevant "end" for the drag's
    /// rubber-banding is now the end of the VISIBLE run, not the full order: the last visible card
    /// can't step further down even with hidden exercises trailing it in `order`.
    ///
    /// `neighbor` is `id`'s new VISIBLE neighbor (`visible[visibleIndex + delta]`); `id` is
    /// removed from `order` and reinserted immediately AFTER `neighbor` when `delta > 0`, or
    /// immediately BEFORE it when `delta < 0` — so a card dragged past a visible neighbor lands
    /// adjacent to it, and every hidden exercise keeps its relative position among the other
    /// hidden ones. When `visible == order` this reduces to exactly `moved`'s own result for every
    /// input (see `ExerciseReorderTests`'s equivalence coverage).
    public static func movedAmongVisible(
        order: [UUID], visible: [UUID], id: UUID, by delta: Int
    ) -> [UUID]? {
        guard delta != 0, let visibleIndex = visible.firstIndex(of: id) else { return nil }
        let targetIndex = visibleIndex + delta
        guard visible.indices.contains(targetIndex), order.contains(id) else { return nil }
        let neighbor = visible[targetIndex]
        var reordered = order
        reordered.removeAll { $0 == id }
        guard let neighborIndex = reordered.firstIndex(of: neighbor) else { return nil }
        reordered.insert(id, at: delta > 0 ? neighborIndex + 1 : neighborIndex)
        return reordered
    }

    /// Re-packs `sortOrder` to `order` (0..<n, contiguous) — the same repack idiom as
    /// `BlockPlanner`'s cycle/day deletes. Exercises not present in `order` keep their existing
    /// `sortOrder` (defensive; every exercise handed to a reorder gesture belongs to the same
    /// day's `sortedExercises`, so this should never trigger in practice).
    public static func apply(order: [UUID], to exercises: [PlannedExercise]) {
        let byID = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
        for (index, id) in order.enumerated() {
            guard let exercise = byID[id] else { continue }
            exercise.sortOrder = index
        }
    }
}
