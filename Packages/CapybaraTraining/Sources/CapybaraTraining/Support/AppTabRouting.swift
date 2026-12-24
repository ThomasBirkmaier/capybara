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

    /// Whether the session on screen stays when the app would open another place by itself, after
    /// a tap on the "This week" widget or a plan import (issue #1114): one whose stopwatch has
    /// been started stays. Leaving a ride's screen ends its recording and lets the trainer go.
    ///
    /// - Parameters:
    ///   - sessionDayID: the day whose session screen is pushed, on `sessionTab`.
    ///   - stopwatchDayID: the day that holds the one stopwatch, running or paused.
    public static func staysOnSession(
        sessionDayID: UUID?, sessionTab: AppTab?, selectedTab: AppTab, stopwatchDayID: UUID?
    ) -> Bool {
        guard let sessionDayID, sessionTab == selectedTab else { return false }
        return WorkoutStopwatchSlot.owns(storedDayID: stopwatchDayID, forDayID: sessionDayID)
    }

    /// How many of the Plan tab's `pageCount` pages stay when a plan import changes a block: those
    /// below the block's first page, and none when it has no page there. A session whose stopwatch
    /// has been started keeps its page and every page below, so only the block's pages above it
    /// close (issue #1114).
    ///
    /// - Parameters:
    ///   - blockPages: the places of the block's pages.
    ///   - session: the place of the page of the session that holds the stopwatch.
    public static func planPagesKept(pageCount: Int, blockPages: [Int], session: Int?) -> Int {
        guard let session else { return blockPages.min() ?? 0 }
        return blockPages.filter { $0 > session }.min() ?? pageCount
    }

    /// Whether the app may look into the Claude folder for a plan by itself (at launch, on return,
    /// on a pull on Today): not while a session runs, which holds the stopwatch or the ride slot.
    /// A finished session's page still open on a tab doesn't count, or a plan made right after the
    /// last session of a block would wait until that page was closed (review 22).
    public static func mayOfferPlans(workoutStateRaw: String, rideStateRaw: String) -> Bool {
        ActiveWorkoutState.decode(workoutStateRaw) == nil && ActiveRideState.decode(rideStateRaw) == nil
    }
}
