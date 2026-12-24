import CapybaraTraining

extension AppRouter {
    /// Issue #1147: remembers `origin` after a link switched from it to `selectedTab`, so one
    /// step back from the page shown now leads there again (nothing when the tab didn't change).
    func beginReturnTrip(from origin: AppTab) {
        returnTrip = TabReturnTrip(origin: origin, destination: selectedTab, depth: pathCount(on: selectedTab))
    }

    /// Issue #1147: `tab`'s path went from `oldCount` to `newCount` pages; one step back from the
    /// page a tab-switching link opened shows the tab the link was tapped on again.
    func pathChanged(on tab: AppTab, from oldCount: Int, to newCount: Int) {
        guard let trip = returnTrip else { return }
        switch trip.outcome(tab: tab, oldCount: oldCount, newCount: newCount) {
        case .stays:
            break
        case .returns:
            returnTrip = nil
            selectedTab = trip.origin
        case .ends:
            returnTrip = nil
        }
    }

    private func pathCount(on tab: AppTab) -> Int {
        switch tab {
        case .start: startPath.count
        case .planning: planningPath.count
        case .ride: ridePath.count
        case .progress: progressPath.count
        }
    }
}
