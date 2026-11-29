import Foundation

/// Pure derivation for `SnapCardStack`'s hold-and-drag reorder lift (issue #410): what the stack
/// should actually render/act on as "lifted", given both the stored id and the gesture's own
/// liveness.
///
/// `SnapCardStack.liftedItemID` is plain `@State`, cleared only from the reorder gesture's own
/// `.onEnded` (`handleReorderEnd`). That's fine as long as `.onEnded` always eventually fires —
/// but a long press shares its `maximumDistance` deadzone with any other gesture recognized on
/// the same card, and a deliberate swipe-right on the active set row (the gesture that opens
/// `SetLogSheet`) rests inside that deadzone long enough to complete the press: `beginLift` fires,
/// `liftedItemID` is set, and then `SetLogSheet` presents and takes the touch. SwiftUI never
/// delivers `.onEnded` to a gesture recognizer whose view got covered mid-recognition, so
/// `handleReorderEnd` — the ONLY code path that clears `liftedItemID` — never runs, and the id is
/// stuck for the rest of the screen's lifetime. Since `.scrollDisabled(liftedItemID != nil)` reads
/// that same stuck state, the whole card stack's scrolling dies with it. The exercise-name context
/// menu is the same shape of hazard (also a long press, also presented outside `SnapCardStack`'s
/// own state), so the fix has to be general: a lift must never be able to outlive the gesture that
/// created it, whatever stole the touch.
///
/// `@GestureState` is the one signal SwiftUI guarantees to reset — to its initial value — when the
/// gesture it's attached to ends OR is interrupted (a presentation stealing the touch counts as
/// interrupted). So the rendered/scroll-gating lift is derived from BOTH `liftedItemID` and that
/// liveness flag rather than from the stored id alone: whichever one goes stale first (the
/// `@GestureState` reset on an orphaned gesture, or `.onEnded` on a completed one) is what clears
/// the effective lift. This is deliberately NOT a replacement for `liftedItemID` — the commit path
/// (`handleReorderChange`/`attemptSwap`/`handleReorderEnd`) keeps reading `liftedItemID` verbatim,
/// so the model write and the animated settle stay ordering-independent of when the `@GestureState`
/// reset lands relative to `.onEnded`.
nonisolated public enum ReorderLiftState {
    /// The lift the stack should render and act on (focus styling, floating offset, the swap
    /// threshold's target id): `liftedID` while the gesture that lifted it is still live, `nil`
    /// the moment it isn't — even if `liftedID` itself hasn't been cleared yet, because the
    /// gesture that would have cleared it never got to.
    public static func effectiveLiftID(liftedID: UUID?, isGestureLive: Bool) -> UUID? {
        isGestureLive ? liftedID : nil
    }

    /// Whether the stack's own scrolling must stay switched off: exactly while there's an
    /// effective lift, so an orphaned gesture (the id stuck but no longer live) releases scrolling
    /// again on its own, with no dependency on `handleReorderEnd` ever having run.
    public static func scrollDisabled(liftedID: UUID?, isGestureLive: Bool) -> Bool {
        effectiveLiftID(liftedID: liftedID, isGestureLive: isGestureLive) != nil
    }
}
