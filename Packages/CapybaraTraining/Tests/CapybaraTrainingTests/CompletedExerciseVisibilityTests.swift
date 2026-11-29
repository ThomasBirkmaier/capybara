import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #391: the live-session "hide fully-logged exercises" toggle. `CompletedExerciseVisibility`
/// is the pure resolver behind it — no persistence, no model write, purely a display filter.
@Suite("CompletedExerciseVisibility")
struct CompletedExerciseVisibilityTests {

    private let a = UUID()
    private let b = UUID()
    private let c = UUID()
    private let d = UUID()
    private var order: [UUID] { [a, b, c, d] }

    @Test("all open: nothing finished, full order shows, nothing toggleable")
    func sr_7fe2f10a_ak_vygw_allOpen() {
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [], isRevealed: false, isReadOnly: false
        )
        #expect(result.visibleIDs == order)
        #expect(result.toggleableCount == 0)
    }

    @Test("mixed, hidden: finished exercises are filtered out, order preserved")
    func sr_7fe2f10a_ak_vygw_mixedHidden() {
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b, d], isRevealed: false, isReadOnly: false
        )
        #expect(result.visibleIDs == [a, c])
        #expect(result.toggleableCount == 2)
    }

    @Test("mixed, revealed: every id shows at its real position, not appended in a block")
    func sr_7fe2f10a_ak_vygw_mixedRevealed() {
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b, d], isRevealed: true, isReadOnly: false
        )
        #expect(result.visibleIDs == order)
        #expect(result.toggleableCount == 2)
    }

    @Test("all finished: the stack must never appear empty, so the full order shows")
    func sr_7fe2f10a_ak_vygw_allFinished() {
        let finished = Set(order)
        let hidden = CompletedExerciseVisibility.resolve(
            order: order, finished: finished, isRevealed: false, isReadOnly: false
        )
        #expect(hidden.visibleIDs == order)
        #expect(hidden.toggleableCount == 0)

        let revealed = CompletedExerciseVisibility.resolve(
            order: order, finished: finished, isRevealed: true, isReadOnly: false
        )
        #expect(revealed.visibleIDs == order)
        #expect(revealed.toggleableCount == 0)
    }

    @Test("read-only: full order shows regardless of finished set, not revealed")
    func sr_7fe2f10a_ak_vygw_readOnlyNotRevealed() {
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b, d], isRevealed: false, isReadOnly: true
        )
        #expect(result.visibleIDs == order)
        #expect(result.toggleableCount == 0)
    }

    @Test("read-only: full order shows regardless of finished set, even revealed")
    func sr_7fe2f10a_ak_vygw_readOnlyRevealed() {
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b, d], isRevealed: true, isReadOnly: true
        )
        #expect(result.visibleIDs == order)
        #expect(result.toggleableCount == 0)
    }

    @Test("empty order: returns empty regardless of other inputs")
    func sr_7fe2f10a_ak_vygw_emptyOrder() {
        let result = CompletedExerciseVisibility.resolve(
            order: [], finished: [a], isRevealed: false, isReadOnly: false
        )
        #expect(result.visibleIDs == [])
        #expect(result.toggleableCount == 0)
    }

    @Test("order preservation across a non-contiguous finished set")
    func sr_7fe2f10a_ak_vygw_orderPreservationNonContiguous() {
        // [A open, B done, C done, D open] — hiding drops B and C, keeping A before D.
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b, c], isRevealed: false, isReadOnly: false
        )
        #expect(result.visibleIDs == [a, d])
        #expect(result.toggleableCount == 2)
    }

    @Test("finished ids absent from the order never affect the count")
    func sr_7fe2f10a_ak_vygw_finishedIdsOutsideOrderDoNotCount() {
        let stranger = UUID()
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b, stranger], isRevealed: false, isReadOnly: false
        )
        #expect(result.visibleIDs == [a, c, d])
        #expect(result.toggleableCount == 1)
    }

    @Test("the expanded card becomes hidden: a finished id that was expanded is absent from visibleIDs")
    func sr_7fe2f10a_ak_pxff_expandedCardBecomesHidden() {
        // Simulates the transition: the athlete was viewing/expanded on `b`, then finished its
        // last set — with reveal off, `b` must vanish from the visible list so the caller can
        // detect the stranded expansion and retarget it.
        let result = CompletedExerciseVisibility.resolve(
            order: order, finished: [b], isRevealed: false, isReadOnly: false
        )
        #expect(!result.visibleIDs.contains(b))
        #expect(result.visibleIDs == [a, c, d])
        #expect(result.toggleableCount == 1)
    }

    // MARK: - retargeting (issue #399, finding 1)

    @Test("both ids already visible: returned unchanged")
    func sr_7fe2f10a_ak_pxff_retargetingBothVisible() {
        let selection = CompletedExerciseVisibility.retargeting(
            expandedID: a, scrolledID: c, visibleIDs: [a, c, d]
        )
        #expect(selection.expandedID == a)
        #expect(selection.scrolledID == c)
    }

    @Test("non-visible expanded id becomes nil")
    func sr_7fe2f10a_ak_pxff_retargetingExpandedNotVisible() {
        let selection = CompletedExerciseVisibility.retargeting(
            expandedID: b, scrolledID: a, visibleIDs: [a, c, d]
        )
        #expect(selection.expandedID == nil)
        #expect(selection.scrolledID == a)
    }

    @Test("non-visible scrolled id becomes the first visible id")
    func sr_7fe2f10a_ak_pxff_retargetingScrolledNotVisible() {
        let selection = CompletedExerciseVisibility.retargeting(
            expandedID: a, scrolledID: b, visibleIDs: [a, c, d]
        )
        #expect(selection.expandedID == a)
        #expect(selection.scrolledID == a)
    }

    @Test("nil ids were never pointed at a card, so they stay nil")
    func sr_7fe2f10a_ak_pxff_retargetingNilIdsStayNil() {
        let selection = CompletedExerciseVisibility.retargeting(
            expandedID: nil, scrolledID: nil, visibleIDs: [a, c, d]
        )
        #expect(selection.expandedID == nil)
        #expect(selection.scrolledID == nil)
    }

    @Test("empty visible list: both retarget to nil")
    func sr_7fe2f10a_ak_pxff_retargetingEmptyVisibleList() {
        let selection = CompletedExerciseVisibility.retargeting(
            expandedID: b, scrolledID: b, visibleIDs: []
        )
        #expect(selection.expandedID == nil)
        #expect(selection.scrolledID == nil)
    }

    @Test("the issue's own scenario: finishing the last open exercise hides it, retargeting off resolve")
    func sr_7fe2f10a_ak_pxff_retargetingComposedWithResolveOnCompletionOfLastExercise() {
        // A/B/C all open; C is finished while A is still open ⇒ resolve hides C. An
        // expanded/scrolled id of C (the just-finished exercise) must retarget off the
        // freshly-resolved visible list rather than stranding on the now-hidden card.
        let exercises = [a, b, c]
        let result = CompletedExerciseVisibility.resolve(
            order: exercises, finished: [c], isRevealed: false, isReadOnly: false
        )
        #expect(result.visibleIDs == [a, b])

        let selection = CompletedExerciseVisibility.retargeting(
            expandedID: c, scrolledID: c, visibleIDs: result.visibleIDs
        )
        #expect(selection.expandedID == nil)
        #expect(selection.scrolledID == a)
    }
}
