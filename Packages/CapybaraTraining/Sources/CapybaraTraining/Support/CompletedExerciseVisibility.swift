import Foundation

/// Pure derivation for the live-session "hide fully-logged exercises" toggle (issue #391): a
/// finished exercise's card disappears from the stack by default, revealable and re-hideable in
/// place via an eye control — no persistence, no model write, ephemeral per-session view state.
/// Mirrors the shape of the deleted `CompactExpandTarget` (issue #298, retired in #390).
nonisolated public enum CompletedExerciseVisibility {

    public struct Result: Equatable {
        public let visibleIDs: [UUID]
        /// The number of finished exercises the eye control governs; 0 ⇒ no control is shown.
        public let toggleableCount: Int
    }

    /// Resolves which exercises the card stack should show, in this precedence order:
    /// 1. `isReadOnly` — a session opened from History is entirely finished work; hiding it would
    ///    leave nothing, and the trailing slot (where the eye control would otherwise sit) is
    ///    already suppressed there.
    /// 2. `finished` empty — nothing to hide yet.
    /// 3. No open exercise remains (every id in `order` is finished) — the issue's "nothing is
    ///    hidden when nothing is open" rule, so the stack can never appear empty; covers a
    ///    reopened day and the moment right before auto-finish.
    /// 4. `isRevealed` — every exercise shows at its REAL position (not appended in a block).
    /// 5. Otherwise — `order` minus `finished`, preserving relative order.
    ///
    /// `toggleableCount` is the number of finished ids actually present in `order` — ids in
    /// `finished` absent from `order` never affect it — and is 0 whenever the full `order` shows
    /// for reasons 1–3, since there is nothing left to toggle.
    public static func resolve(
        order: [UUID], finished: Set<UUID>, isRevealed: Bool, isReadOnly: Bool
    ) -> Result {
        guard !isReadOnly else { return Result(visibleIDs: order, toggleableCount: 0) }
        guard !finished.isEmpty else { return Result(visibleIDs: order, toggleableCount: 0) }
        guard order.contains(where: { !finished.contains($0) }) else {
            return Result(visibleIDs: order, toggleableCount: 0)
        }
        let toggleableCount = order.count { finished.contains($0) }
        if isRevealed {
            return Result(visibleIDs: order, toggleableCount: toggleableCount)
        }
        return Result(
            visibleIDs: order.filter { !finished.contains($0) }, toggleableCount: toggleableCount
        )
    }

    /// The `expandedExerciseID`/`scrolledExerciseID` pair `TrainingSessionScreen` retargets a
    /// hide against, so a card that just left `visibleIDs` never keeps either pointed at it.
    public struct Selection: Equatable {
        public let expandedID: UUID?
        public let scrolledID: UUID?

        public init(expandedID: UUID?, scrolledID: UUID?) {
            self.expandedID = expandedID
            self.scrolledID = scrolledID
        }
    }

    /// Encodes the "a hide can strand the expanded/scrolled card" rule shared by
    /// `TrainingSessionScreen`'s two call sites (issue #399, finding 1): the eye control
    /// (`toggleCompletedVisibility`, hiding on) and a completion that itself hides the
    /// just-finished exercise (`toggleCompleted`, when `SessionLogStore`'s forward-only
    /// auto-advance has no next exercise to move to — e.g. finishing the day's LAST exercise
    /// while an earlier one is still open). Both need the exact same fallback, so it lives here
    /// once instead of twice, mirroring today's inline rule exactly: a non-nil `expandedID` no
    /// longer in `visibleIDs` becomes nil (there is nothing sensible to expand instead — the
    /// standard stack simply shows no expanded card); a non-nil `scrolledID` no longer in
    /// `visibleIDs` becomes `visibleIDs.first` (the stack still needs something to rest on — note
    /// this is itself nil for an empty `visibleIDs`). An id already present in `visibleIDs`, or
    /// already nil, is returned unchanged — a nil id was never "pointed at" a card, so there is
    /// nothing to retarget.
    public static func retargeting(
        expandedID: UUID?, scrolledID: UUID?, visibleIDs: [UUID]
    ) -> Selection {
        var newExpanded = expandedID
        if let id = expandedID, !visibleIDs.contains(id) {
            newExpanded = nil
        }
        var newScrolled = scrolledID
        if let id = scrolledID, !visibleIDs.contains(id) {
            newScrolled = visibleIDs.first
        }
        return Selection(expandedID: newExpanded, scrolledID: newScrolled)
    }
}
