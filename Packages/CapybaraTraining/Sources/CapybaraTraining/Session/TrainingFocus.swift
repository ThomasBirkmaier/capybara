import Foundation

/// Which exercise the live training view shows (issue #565). There is no card to scroll any
/// more: one exercise is current, every other open exercise is one tap away, and the exercise the
/// athlete last left while it was still open is remembered as "back to". Pure id logic, so the
/// view only supplies the day's order and an "is still open" test.
public enum TrainingFocus {

    /// The remembered "back to" exercise after the athlete switches from `current` to `target`.
    /// Leaving an exercise that is still open remembers it; leaving a finished one keeps the old
    /// memory. Switching to the remembered exercise itself clears it.
    public static func previousAfterSwitch(
        from current: UUID?, to target: UUID, previous: UUID?, isOpen: (UUID) -> Bool
    ) -> UUID? {
        guard current != target else { return previous }
        var remembered = previous
        if let current, isOpen(current) {
            remembered = current
        }
        return remembered == target ? nil : remembered
    }

    /// Where to go once `resolved` (the current exercise) is finished or skipped: back to the
    /// remembered exercise while it is still open, else the next open exercise after `resolved`
    /// in the day's order, wrapping around to the ones before it. nil when nothing is open.
    public static func nextAfterResolving(
        _ resolved: UUID, previous: UUID?, order: [UUID], isOpen: (UUID) -> Bool
    ) -> UUID? {
        if let previous, previous != resolved, order.contains(previous), isOpen(previous) {
            return previous
        }
        guard let index = order.firstIndex(of: resolved) else {
            return order.first { $0 != resolved && isOpen($0) }
        }
        let rotated = order[(index + 1)...] + order[..<index]
        return rotated.first { isOpen($0) }
    }

    /// The "back to" exercise worth showing: remembered, not the current one, and still open.
    public static func visiblePrevious(
        current: UUID?, previous: UUID?, isOpen: (UUID) -> Bool
    ) -> UUID? {
        guard let previous, previous != current, isOpen(previous) else { return nil }
        return previous
    }

    /// The open exercises listed below the current one, in plan order, without the current one
    /// and without the one already offered as "back to".
    public static func openQueue(
        order: [UUID], current: UUID?, previous: UUID?, isOpen: (UUID) -> Bool
    ) -> [UUID] {
        let back = visiblePrevious(current: current, previous: previous, isOpen: isOpen)
        return order.filter { $0 != current && $0 != back && isOpen($0) }
    }

    /// The exercise to show when none is chosen yet or the chosen one is gone: the first open
    /// one, else the first of the day.
    public static func fallback(order: [UUID], isOpen: (UUID) -> Bool) -> UUID? {
        order.first(where: isOpen) ?? order.first
    }
}
