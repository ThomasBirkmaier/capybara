import Foundation
import SwiftData

// MARK: - The route (issues #178, #319, #388)

/// What the app does around the stopwatch slot without a session screen asking for it: the
/// pushed session screen coming and going, and the launch.
public extension SessionCoordinator {

    /// The session screen of `dayID` went away (Back, the swipe, a dismiss, another day's session
    /// taking its place): its running stopwatch pauses, so the peek bar shows a time that stands
    /// still. Only the screen's own pop does this; the app going to the background pauses nothing
    /// (issue #388). Finish and Skip have cleared the slot by then, and a read-only screen
    /// (History) or another day's stopwatch is never touched.
    func screenClosed(dayID: UUID, isReadOnly: Bool, now: Date) {
        guard !isReadOnly, let state = stopwatch(of: dayID), state.isRunning else { return }
        slots.workoutRaw = state.paused(at: now).encoded()
    }

    /// The session screen of `dayID` opened: its paused stopwatch runs on. Not after a pause the
    /// athlete chose (review R-3), and not after one the idle cap opened for longer than its own
    /// threshold (issue #361): coming back must not re-arm a stopwatch that had just gone idle.
    /// One `now` feeds the check and the write.
    func screenOpened(dayID: UUID, isReadOnly: Bool, now: Date) {
        guard !isReadOnly, let state = stopwatch(of: dayID), !state.isRunning, !state.pausedByHand,
              IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: now)
        else { return }
        slots.workoutRaw = state.resumed(at: now).encoded()
    }
}

// MARK: - The launch (issues #254, #319, review R-8)

public extension SessionCoordinator {

    /// Review R-8: a ride whose stopwatch still runs at launch was ended by iOS, not by the
    /// rider. The planned ride the launch picks up with its devices and recording
    /// (`RideRecordingFlow.pickUpAtLaunch`), before any screen exists; nil when none is.
    func rideToPickUpAtLaunch() -> TrainingDay? {
        guard let state = slots.workout, state.isRunning, slots.ride?.dayId == state.dayId,
              let day = try? Self.day(id: state.dayId, in: context), day.isCycling, day.status == .planned
        else { return nil }
        return day
    }

    /// Launch-time healing (issue #319): a force quit or a crash with a session screen pushed
    /// leaves the stopwatch running, because only the screen's own pop pauses it. It stops at the
    /// last thing the app recorded (the day's last logged set, else a ride's heartbeat), never
    /// at the launch itself (`CrashedSessionNormalizer`). A stopwatch that is already paused, the
    /// usual case, is left alone before anything is fetched (issue #344).
    ///
    /// `pickedUpRide` is the ride the launch picked up and the rider rides on again (review
    /// R-8): its running stopwatch isn't orphaned.
    ///
    /// First, slots a finished ride still holds are freed (issue #1114): the app ended between
    /// saving the ride and clearing them.
    func healOrphanedStopwatch(pickedUpRide: UUID?, now: Date) {
        releaseFinishedRide()
        guard let state = slots.workout, state.isRunning, state.dayId != pickedUpRide else { return }
        let day = try? Self.day(id: state.dayId, in: context)
        let anchor = day?.latestCompletedAt
            ?? ActiveRideState.lastSeenRunning(in: slots.rideRaw, forDayID: state.dayId)
        guard let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: anchor, now: now),
              normalized != state
        else { return }
        slots.workoutRaw = normalized.encoded()
    }

    /// Frees the stopwatch, ride state and recording of a completed ride: all of it is stored on
    /// the day by then. Not a strength day's, which stays editable once finished or skipped and may
    /// run the stopwatch again.
    private func releaseFinishedRide() {
        for dayID in Set([slots.workout?.dayId, slots.ride?.dayId].compactMap(\.self)) {
            guard let day = try? Self.day(id: dayID, in: context), day.isCycling, day.status == .completed
            else { continue }
            release(dayID: dayID)
        }
    }

    /// Issue #254: a stopwatch whose day is gone (its block was deleted under the minimized
    /// session) is dropped, so the peek bar doesn't stick forever. What else the gone day held
    /// goes with it: a ride state left behind would keep the app waiting for a session that can
    /// no longer end. `liveDayIDs` are the days that exist.
    func releaseStaleSession(liveDayIDs: Set<UUID>) {
        guard let state = slots.workout, StaleWorkoutSession.isStale(state: state, liveDayIDs: liveDayIDs)
        else { return }
        release(dayID: state.dayId)
    }
}
