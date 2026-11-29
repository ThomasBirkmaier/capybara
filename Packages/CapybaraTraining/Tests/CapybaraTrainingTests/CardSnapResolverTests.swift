import Testing
import Foundation
@testable import CapybaraTraining

@Suite("CardSnapResolver")
struct CardSnapResolverTests {

    // MARK: Trailing runway — the last card must be able to rest at the top anchor.

    @Test func sr_7fe2f10a_ak_gx53_shortLastCardGetsRunwayUpToOneViewport() {
        // Last card top 1614, trailing content ends at 2080 → only 466pt below the top;
        // the runway fills up to the 600pt viewport.
        let runway = CardSnapResolver.trailingRunway(
            viewportHeight: 600, lastPageTop: 1614, contentBottom: 2080, minimum: 32
        )
        #expect(runway == 134)
    }

    @Test func sr_7fe2f10a_ak_gx53_tallLastCardKeepsMinimumPadding() {
        // More than a viewport of content below the last card's top → base padding only.
        let runway = CardSnapResolver.trailingRunway(
            viewportHeight: 600, lastPageTop: 414, contentBottom: 2080, minimum: 32
        )
        #expect(runway == 32)
    }

    @Test func sr_7fe2f10a_ak_gx53_unmeasuredGeometryFallsBackToMinimum() {
        #expect(CardSnapResolver.trailingRunway(
            viewportHeight: 0, lastPageTop: 100, contentBottom: 500, minimum: 32
        ) == 32)
        #expect(CardSnapResolver.trailingRunway(
            viewportHeight: 600, lastPageTop: 100, contentBottom: 0, minimum: 32
        ) == 32)
    }

    @Test func sr_7fe2f10a_ak_gx53_runwayMakesTheScrollClampLandOnTheLastCardTop() {
        // Reachability identity (issue #203): padding the content out to
        // contentBottom + runway must make the scroll view's clamp
        // (contentHeight − viewport) land exactly on the last card's top, so both
        // gesture snaps and anchored programmatic jumps can seat the last card.
        let lastPageTop = 1614.0
        let contentBottom = 1700.0
        let viewportHeight = 600.0
        let runway = CardSnapResolver.trailingRunway(
            viewportHeight: viewportHeight,
            lastPageTop: lastPageTop,
            contentBottom: contentBottom,
            minimum: 32
        )
        #expect(abs((contentBottom + runway) - viewportHeight - lastPageTop) < 0.001)
    }

    // MARK: Focus after removal — deleting the focused card must hand focus to a neighbour.

    @Test func sr_7fe2f10a_ak_pxff_focusAfterRemovingMiddleCardSlidesToNext() {
        #expect(CardSnapResolver.focusAfterRemoval(order: [1, 2, 3, 4], removed: 2) == 3)
    }

    @Test func sr_7fe2f10a_ak_pxff_focusAfterRemovingFirstCardMovesToNewFirst() {
        #expect(CardSnapResolver.focusAfterRemoval(order: [1, 2, 3, 4], removed: 1) == 2)
    }

    @Test func sr_7fe2f10a_ak_pxff_focusAfterRemovingLastCardMovesToNewLast() {
        #expect(CardSnapResolver.focusAfterRemoval(order: [1, 2, 3, 4], removed: 4) == 3)
    }

    @Test func sr_7fe2f10a_ak_pxff_focusAfterRemovingOnlyCardIsNil() {
        #expect(CardSnapResolver.focusAfterRemoval(order: [1], removed: 1) == nil)
    }

    @Test func sr_7fe2f10a_ak_pxff_focusAfterRemovingUnknownIdKeepsLast() {
        // Defensive: an id that isn't in the list leaves the survivors untouched.
        #expect(CardSnapResolver.focusAfterRemoval(order: [1, 2, 3], removed: 9) == 3)
    }
}
