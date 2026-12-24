import SwiftUI

extension AppRouter {
    /// Issue #1098: "Import rides from …" under the paired Edge in Devices leads to the import in
    /// Ride › All rides instead of naming the way there. From the Settings sheet it closes the sheet
    /// and switches to the Ride tab; on the Ride tab it pushes the import on top. A live ride on
    /// the Ride tab's path is never popped (as in `openWorkout`): the import goes on top of it.
    func openActivityImport() {
        isSettingsPresented = false
        selectedTab = .ride
        let holdsRide = ridePath.contains { route in
            if case .workout = route { true } else { false }
        }
        if holdsRide || ridePath.first == .devices {
            ridePath.append(.importActivities)
        } else {
            ridePath = [.allRides, .importActivities]
        }
    }
}
