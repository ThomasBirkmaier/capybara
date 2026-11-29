import Foundation

/// The app's three tabs since issue #515: Today, Plan (`planning`) and Ride (#464). Raw values are
/// persisted (`AppTabRouting.selectedTabKey`), so keep the case names stable — renaming one
/// changes the stored contract. The former History and Settings tabs are gone: a stored "history"
/// restores to the Plan tab (its earlier blocks live there now), anything else unknown to `.start`.
nonisolated public enum AppTab: String, Hashable, Sendable, CaseIterable {
    case start
    /// The Plan tab (raw value kept from the former Planning tab).
    case planning
    /// Issue #464: free rides and the interval library.
    case ride
    /// Issue #520: "Is it working?" — trend per main lift and for the bike, history and load.
    case progress
}

/// Pure tab-selection/persistence rules behind `AppRouter`: which tab to start on, and whether a
/// given selection change should be written back to `UserDefaults`.
nonisolated public enum AppTabRouting {
    public static let selectedTabKey = "selectedTab"
    /// The raw value the former History tab was stored under (issue #515).
    static let legacyHistoryRaw = "history"

    /// - Parameters:
    ///   - initialTab: when provided (DEBUG launch-argument smokes) it forces the starting tab
    ///     *without* persisting it.
    ///   - storedRaw: the raw value last persisted under `selectedTabKey`, if any.
    /// - Returns: the tab to start on, and whether subsequent selection changes should persist.
    public static func initialSelection(
        initialTab: AppTab?,
        storedRaw: String?
    ) -> (tab: AppTab, persists: Bool) {
        if let initialTab {
            return (initialTab, false)
        }
        let tab: AppTab = storedRaw == legacyHistoryRaw
            ? .planning
            : storedRaw.flatMap(AppTab.init(rawValue:)) ?? .start
        return (tab, true)
    }

    /// Whether a selection change from `oldTab` to `newTab` should be written to `UserDefaults`.
    public static func shouldPersist(persistsSelection: Bool, newTab: AppTab, oldTab: AppTab) -> Bool {
        persistsSelection && newTab != oldTab
    }
}
