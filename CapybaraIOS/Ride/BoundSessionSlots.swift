import CapybaraTraining
import SwiftUI

/// The session slots behind a screen's own `@AppStorage` properties (issue #676). What
/// `SessionCoordinator` writes through them reaches the screen in the same update as the
/// `@State` it sets beside the call, as when the screen wrote the properties itself: a ride
/// start is live in the very pass that drops the ready state, so the ride screen is never
/// torn down in between.
final class BoundSessionSlots: SessionSlots {
    @Binding var workoutRaw: String
    @Binding var rideRaw: String

    /// `ride` is nil on a screen that doesn't observe the ride state (the strength session,
    /// Today): the stored value is used as it is.
    init(workout: Binding<String>, ride: Binding<String>? = nil) {
        _workoutRaw = workout
        _rideRaw = ride ?? Binding(
            get: { UserDefaults.standard.string(forKey: ActiveRideState.storageKey) ?? "" },
            set: { UserDefaults.standard.set($0, forKey: ActiveRideState.storageKey) }
        )
    }
}
