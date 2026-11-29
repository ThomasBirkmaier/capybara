import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #410: `ReorderLiftState` derives the reorder lift `SnapCardStack` actually renders/acts
/// on from BOTH the stored `liftedItemID` and the reorder gesture's own `@GestureState` liveness —
/// so a lift orphaned by a presentation stealing the touch (`SetLogSheet`, the exercise-name
/// context menu) can never leave the stack's scrolling disabled forever.
@Suite("ReorderLiftState")
struct ReorderLiftStateTests {

    private let liftedID = UUID()

    @Test("live gesture with a lifted id: that id is effective, scrolling disabled")
    func sr_3b77659c_ak_wsw5_liveGestureWithLift() {
        #expect(ReorderLiftState.effectiveLiftID(liftedID: liftedID, isGestureLive: true) == liftedID)
        #expect(ReorderLiftState.scrollDisabled(liftedID: liftedID, isGestureLive: true))
    }

    @Test(
        """
        issue #410 regression: a lifted id whose gesture is no longer live yields no effective \
        lift and does NOT disable scrolling
        """
    )
    func sr_3b77659c_ak_wsw5_orphanedLiftDoesNotEffectivelyLiftOrDisableScrolling() {
        // This is the exact shape of the bug: `liftedItemID` is stuck non-nil because a
        // presentation (SetLogSheet, the exercise-name context menu) stole the touch before
        // `handleReorderEnd` could clear it — but the gesture's own `@GestureState` has already
        // reset. The effective lift — and the scroll gate that rides on it — must ignore the
        // stale stored id and follow the gesture's liveness instead.
        #expect(ReorderLiftState.effectiveLiftID(liftedID: liftedID, isGestureLive: false) == nil)
        #expect(!ReorderLiftState.scrollDisabled(liftedID: liftedID, isGestureLive: false))
    }

    @Test("no lift at all, gesture live: nil effective id, scrolling not disabled")
    func sr_3b77659c_ak_wsw5_noLiftGestureLive() {
        #expect(ReorderLiftState.effectiveLiftID(liftedID: nil, isGestureLive: true) == nil)
        #expect(!ReorderLiftState.scrollDisabled(liftedID: nil, isGestureLive: true))
    }

    @Test("no lift at all, gesture not live: nil effective id, scrolling not disabled")
    func sr_3b77659c_ak_wsw5_noLiftGestureNotLive() {
        #expect(ReorderLiftState.effectiveLiftID(liftedID: nil, isGestureLive: false) == nil)
        #expect(!ReorderLiftState.scrollDisabled(liftedID: nil, isGestureLive: false))
    }
}
