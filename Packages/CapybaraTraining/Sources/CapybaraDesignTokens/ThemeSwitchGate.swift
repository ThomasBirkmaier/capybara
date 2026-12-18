import Foundation

/// When a new color scheme may take effect (issue #954). Switching rebuilds the tabs, and a
/// rebuild during a session would close its screen and let go of the ride's devices, so the
/// scheme can't be picked while a strength session or a ride is open, and a picked scheme takes
/// effect only once none is.
nonisolated public enum ThemeSwitchGate {
    /// Whether the scheme is locked right now.
    /// - Parameters:
    ///   - hasActiveWorkout: the shared stopwatch slot holds a day (running or minimized).
    ///   - hasActiveRide: a ride's state is stored.
    ///   - hasSessionScreen: a training or ride screen is pushed on a tab.
    ///   - holdsDevices: a screen holds the ride's devices connected.
    public static func isLocked(
        hasActiveWorkout: Bool, hasActiveRide: Bool, hasSessionScreen: Bool, holdsDevices: Bool
    ) -> Bool {
        hasActiveWorkout || hasActiveRide || hasSessionScreen || holdsDevices
    }

    /// The scheme to apply now: the selected one when it differs from the applied one and
    /// nothing locks the switch, else nil (nothing to do, or wait).
    public static func themeToApply(
        selected: AppearanceTheme, applied: AppearanceTheme, isLocked: Bool
    ) -> AppearanceTheme? {
        guard selected != applied, !isLocked else { return nil }
        return selected
    }
}
