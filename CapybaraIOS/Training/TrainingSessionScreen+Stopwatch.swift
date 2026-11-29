import SwiftUI
import SwiftData
import CapybaraTraining

// MARK: - Start & stopwatch arming (issues #509, #600)

// The rules live in the package (`StrengthSessionFlow`, issue #676); the screen only asks first
// where arming would take another day's stopwatch.
extension TrainingSessionScreen {
    /// Issue #600: the live view offers Start until the stopwatch runs or a set is logged —
    /// except while a ride holds the slot, where Start could not arm anything.
    var offersStart: Bool {
        guard let day else { return false }
        return flow(day).offersStart(now: Date())
    }

    /// Issue #600: Start arms the stopwatch now, so the warm-up before the first set counts.
    /// Taking another running strength day's stopwatch asks first, like the first set does.
    func startTapped() {
        if firstSetTakesOver {
            showStartTakeOver = true
        } else {
            armStopwatch(at: Date())
        }
    }

    /// Whether arming here (Start or a set) would take the stopwatch from another running
    /// strength day — asked first (issues #509, #600), so a stray tap while browsing another
    /// day never stops the session that is actually running.
    var firstSetTakesOver: Bool {
        guard let day else { return false }
        return flow(day).armTakesOver(now: Date())
    }

    /// Start, the confirmed take-over, or the first logged set arms the day's stopwatch.
    func armStopwatch(at now: Date) {
        guard let day else { return }
        flow(day).arm(now: now)
    }
}
