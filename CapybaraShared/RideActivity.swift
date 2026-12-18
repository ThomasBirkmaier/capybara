import ActivityKit
import CapybaraDesignTokens
import Foundation

// Compiled into both the app and the widget extension (issue #962), like `RestActivity.swift`:
// the app starts, updates and ends the ride's Live Activity (`RideLiveActivityController`), the
// extension draws it (`RideLiveActivity`). The status comes from the package
// (`RideActivityContent`) as `RideActivityStatus`, a type of the shared `CapybaraDesignTokens`
// library, which is all the extension links.

/// A ride's Live Activity: one per ride, started while a ride screen holds the ride's devices,
/// updated on an interval change or every few seconds, and ended with the ride.
nonisolated struct RideActivityAttributes: ActivityAttributes {
    typealias ContentState = RideActivityStatus

    /// The ride's training day.
    var dayID: UUID
    /// The athlete's color scheme (`AppearanceTheme.rawValue`) when the ride began; nil reads as
    /// Lavender. The scheme can't change during a ride.
    var themeRawValue: String?
}
