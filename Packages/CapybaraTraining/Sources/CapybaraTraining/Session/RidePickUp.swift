import Foundation

/// Review R-8: a ride whose stopwatch still ran when the app launched was ended by iOS (or the
/// app crashed), not by the rider. The launch picks it up before any screen exists, also when
/// iOS relaunches the app in the background because a sensor spoke (Bluetooth state
/// restoration).
///
/// Nothing says the time since then was ridden, so the stopwatch first stops at the ride's last
/// sign of life, as the launch's healing does (`CrashedSessionNormalizer`). It runs on only once
/// the devices show the rider pedalling within `wait`; the gap counts as a pause. Without that,
/// or once the ride is paused or ended by anyone, the pick-up lets the devices go.
nonisolated public enum RidePickUp {
    /// How long the pick-up waits for the rider to pedal.
    public static let wait: TimeInterval = 60

    nonisolated public enum Phase: Equatable, Sendable {
        /// Paused at the last sign of life; resumes on pedalling before `until`.
        case waiting(until: Date)
        /// Running again; follows the stored stopwatch until it stops.
        case riding
    }

    nonisolated public enum Step: Equatable, Sendable {
        /// Keep holding the devices; nothing is recorded.
        case wait
        /// Store this running stopwatch; the ride goes on.
        case resume(ActiveWorkoutState)
        /// The stopwatch runs (resumed here or by a screen): record on it.
        case follow(ActiveWorkoutState)
        /// Let the devices go.
        case end
    }

    /// The running `state` stopped at the ride's last sign of life (`lastSeenRunning`).
    public static func healed(_ state: ActiveWorkoutState, lastSeenRunning: Date?, now: Date) -> ActiveWorkoutState {
        CrashedSessionNormalizer.normalize(state: state, anchor: lastSeenRunning, now: now) ?? state
    }

    /// What the pick-up of `dayID`'s ride does next, from the stored stopwatch.
    public static func next(
        stored: ActiveWorkoutState?, dayID: UUID, phase: Phase, isPedalling: Bool, now: Date
    ) -> Step {
        guard let stored, stored.dayId == dayID else { return .end }
        if stored.isRunning { return .follow(stored) }
        guard case .waiting(let until) = phase, !stored.pausedByHand, now < until else { return .end }
        return isPedalling ? .resume(stored.resumed(at: now)) : .wait
    }
}
