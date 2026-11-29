import Foundation

/// Pure support math for the snap-card stack. Snapping itself is the system
/// `.viewAligned(limitBehavior: .alwaysByOne)` behavior over viewport-capped cards
/// (issue #231 — the custom rest-target resolver that used to live here re-derived paging
/// physics from callback-timing state and fell apart on real devices); what remains here
/// is the geometry the view can't express declaratively: the trailing runway that lets the
/// last card rest at the top anchor, and focus reassignment after a card is removed.
nonisolated public enum CardSnapResolver {

    /// Bottom padding needed below the trailing content so the LAST card can rest at the
    /// top anchor: the scroll view clamps its offset to contentHeight − viewport, so a
    /// last card with less than one viewport of content beneath its top can never reach
    /// the anchor — and thus never becomes the focused card.
    ///
    /// - Parameters:
    ///   - viewportHeight: visible height of the scroll container.
    ///   - lastPageTop: top of the last card (content coordinates).
    ///   - contentBottom: bottom of the trailing content WITHOUT this padding.
    ///   - minimum: base bottom padding that always applies.
    /// - Returns: the padding to place below the content.
    public static func trailingRunway(
        viewportHeight: Double,
        lastPageTop: Double,
        contentBottom: Double,
        minimum: Double
    ) -> Double {
        guard viewportHeight > 0, contentBottom > lastPageTop else { return minimum }
        return max(minimum, viewportHeight - (contentBottom - lastPageTop))
    }

    /// Which card should take focus after `removed` is deleted from `order` (cards in layout
    /// order): the card that slides into the freed slot, or the new last card when the tail
    /// was removed, and nil once the list is empty. A focus stack whose active id was just
    /// deleted would otherwise match nothing and leave every card dimmed and inert.
    public static func focusAfterRemoval<ID: Equatable>(order: [ID], removed: ID) -> ID? {
        let survivors = order.filter { $0 != removed }
        guard !survivors.isEmpty else { return nil }
        let removedIndex = order.firstIndex(of: removed) ?? survivors.count
        return survivors[min(removedIndex, survivors.count - 1)]
    }
}
