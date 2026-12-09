import Foundation

/// What the sensor hub writes to the stopwatch slot and the ride state while it holds a ride's
/// devices (issue #676): picking a ride up at launch and following it (review R-8), the pause at
/// the plan's end with the screen locked (R-7), the heartbeat beside the saved recording and a
/// stopwatch moved by a jump of the wall clock (R-14). The hub keeps the devices, the recorder,
/// its own copy of the stopwatch and its timers; the session walk plays the same functions.
///
/// The hub acts beside the screens, so it never writes the stopwatch blindly: every write here
/// goes through `store`, which replaces only the state that was read for it.
public struct RideRecordingFlow {
    public let slots: any SessionSlots

    /// What a pick-up at launch begins with: the stopwatch stopped at the ride's last sign of
    /// life, and the wait for the rider.
    public typealias PickUp = (clock: ActiveWorkoutState, phase: RidePickUp.Phase)

    /// `slots` default to the ones in the standard user defaults.
    public init(slots: (any SessionSlots)? = nil) {
        self.slots = slots ?? StoredSessionSlots()
    }

    /// Writes the stopwatch only while the slot still holds `expected` of the same day, so the
    /// hub never overwrites a change made meanwhile or another day's stopwatch
    /// (`WorkoutStopwatchSlot`'s ownership rule). Returns whether it was written.
    @discardableResult
    public func store(_ state: ActiveWorkoutState, replacing expected: ActiveWorkoutState) -> Bool {
        guard let stored = slots.workout, stored == expected,
              WorkoutStopwatchSlot.owns(storedDayID: stored.dayId, forDayID: state.dayId)
        else { return false }
        slots.workoutRaw = state.encoded()
        return true
    }

    // MARK: - Picking a ride up (review R-8)

    /// The launch picks the running ride of `dayID` up: nothing says the time since the app was
    /// ended was ridden, so the stopwatch first stops at the ride's last sign of life, and the
    /// pick-up waits for the rider to pedal (`RidePickUp`). Nil, and nothing written, when the
    /// stopwatch isn't this ride's or doesn't run.
    public func pickUpAtLaunch(dayID: UUID, now: Date) -> PickUp? {
        guard let stored = slots.workout, stored.dayId == dayID, stored.isRunning else { return nil }
        let healed = RidePickUp.healed(
            stored, lastSeenRunning: ActiveRideState.lastSeenRunning(in: slots.rideRaw, forDayID: dayID), now: now
        )
        guard store(healed, replacing: stored) else { return nil }
        let phase = RidePickUp.Phase.waiting(until: now.addingTimeInterval(RidePickUp.wait))
        return (clock: healed, phase: phase)
    }

    /// One step of the pick-up of `dayID`'s ride, from the stored stopwatch: wait, run on once
    /// the rider pedals (`.resume`, stored here with the ride's heartbeat), follow a stopwatch
    /// that runs again, or end. The caller keeps the phase: `.riding` after `.resume` and
    /// `.follow`, none after `.end`.
    public func followPickedUp(
        dayID: UUID, phase: RidePickUp.Phase, isPedalling: Bool, now: Date
    ) -> RidePickUp.Step {
        let step = RidePickUp.next(
            stored: slots.workout, dayID: dayID, phase: phase, isPedalling: isPedalling, now: now
        )
        guard case .resume(let resumed) = step else { return step }
        guard let stored = slots.workout, store(resumed, replacing: stored) else { return .wait }
        markSeenRunning(dayID: dayID, now: now)
        return step
    }

    /// Another ride's screen takes the devices from the picked-up ride of `dayID`: nothing
    /// records that ride any more, so its stopwatch pauses, as when its own screen is left.
    public func pausePickedUp(dayID: UUID, now: Date) {
        guard let stored = slots.workout, stored.dayId == dayID, stored.isRunning else { return }
        store(stored.paused(at: now), replacing: stored)
    }

    // MARK: - The heartbeat

    /// The heartbeat the ride screen writes too (`ActiveRideState.lastSeenRunning`), moved along
    /// with the saved recording: with the screen locked only the hub sees the ride running, and
    /// an app kill must not restart the stopwatch behind what the file holds. Only onto the
    /// state of `dayID`'s own ride.
    public func markSeenRunning(dayID: UUID, now: Date) {
        guard var ride = slots.ride, ride.dayId == dayID else { return }
        ride.lastSeenRunning = now
        slots.rideRaw = ride.encoded()
    }

    /// The heartbeat beside a save of `dayID`'s recording, while `clock` (the hub's copy of the
    /// stopwatch) runs for that ride. It goes on also when the recording holds no value yet
    /// (Fable review B4): a ride by the clock alone has no device keeping the app awake once the
    /// screen locks, so the save on the way into the background is its last sign of life, and
    /// a kill after it would otherwise heal the ride back to the screen's last beat.
    public func markSeenRunning(dayID: UUID, clock: ActiveWorkoutState?, now: Date) {
        guard let clock, clock.dayId == dayID, clock.isRunning else { return }
        markSeenRunning(dayID: dayID, now: now)
    }
}
