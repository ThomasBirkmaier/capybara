import Foundation

/// Issue #1147: a link that switches to another tab and opens a page there (a week on a block's
/// "Done" page in Progress → the block in Plan, Today's block card → Plan, Today's 1RM hint →
/// Progress) remembers the tab it came from. One step back from the page it landed on returns to
/// that tab, whose pages are still where the athlete left them.
nonisolated public struct TabReturnTrip: Hashable, Sendable {
    /// The tab the link was tapped on.
    public let origin: AppTab
    /// The tab the link switched to.
    public let destination: AppTab
    /// How many pages the destination's path held right after the link: its top one is the page
    /// the athlete landed on.
    public let depth: Int

    /// What a change of a tab's path means for the trip.
    public enum Outcome: Equatable, Sendable {
        /// The trip still stands: another tab's path changed, or the athlete went deeper.
        case stays
        /// One step back from the landing page: return to `origin`.
        case returns
        /// Any other way below the landing page (a jump to the root, a replaced path): the trip ends.
        case ends
    }

    /// `nil` for a link that stays on its tab or opens no page there, which has nothing to return from.
    public init?(origin: AppTab, destination: AppTab, depth: Int) {
        guard origin != destination, depth > 0 else { return nil }
        self.origin = origin
        self.destination = destination
        self.depth = depth
    }

    /// What `tab`'s path going from `oldCount` to `newCount` pages means for the trip.
    public func outcome(tab: AppTab, oldCount: Int, newCount: Int) -> Outcome {
        guard tab == destination, newCount < depth else { return .stays }
        return oldCount == depth && newCount == depth - 1 ? .returns : .ends
    }

    /// Whether the trip still stands once `selectedTab` is shown: a tap on another tab ends it.
    public func stands(whileShowing selectedTab: AppTab) -> Bool {
        selectedTab == destination
    }
}
