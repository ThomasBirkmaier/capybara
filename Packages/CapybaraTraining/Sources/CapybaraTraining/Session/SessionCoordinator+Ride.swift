import Foundation
import SwiftData

/// The ride screens' part: start and take-over, pause, the plan's end, skipped intervals, the
/// ride's end with its summary, discard and skip.
public extension SessionCoordinator {

    // MARK: - Start

    /// "Start ride" goes through the stopwatch slot's claim (issue #305): a free slot starts a
    /// fresh ride, the day's own stopwatch runs on. False when another session holds the slot;
    /// that one is only replaced after the take-over prompt (`takeOverAndStartRide`).
    ///
    /// `freeRide` are a free ride's trainer settings to start with (nil on a planned ride),
    /// `profile` the values the ride's targets are frozen with.
    func startRide(
        _ day: TrainingDay, freeRide: FreeRide.Settings?, profile: PowerProfile?, now: Date
    ) -> Bool {
        let stored = slots.workout
        let isFresh = WorkoutStopwatchSlot.startClaim(storedDayID: stored?.dayId, forDayID: day.id) == .startFreely
        guard let state = WorkoutStopwatchSlot.startWrite(storedState: stored, forDayID: day.id, now: now) else {
            return false
        }
        let fresh = isFresh ? FreshStart(freeRide: freeRide, profile: profile, startedAt: now) : nil
        beginRide(day, state: state, fresh: fresh)
        return true
    }

    /// The confirmed take-over: a fresh stopwatch for this ride. A ride that held the stopwatch
    /// goes back to planned and its recording goes (review R-11), as the prompt said; a strength
    /// day keeps its time (`RideDayActions.displace`).
    func takeOverAndStartRide(
        _ day: TrainingDay, freeRide: FreeRide.Settings?, profile: PowerProfile?, now: Date
    ) {
        if let displaced = slots.workout, displaced.dayId != day.id {
            recordings?.clearRecording(dayID: displaced.dayId)
            RideDayActions.displace(displaced, now: now, context: context)
        }
        beginRide(
            day, state: .running(dayId: day.id, startedAt: now),
            fresh: FreshStart(freeRide: freeRide, profile: profile, startedAt: now)
        )
    }

    /// The Ride tab's take-over prompt, confirmed before the new ride's day exists: the session
    /// that holds the stopwatch gives it up as in `takeOverAndStartRide`, and a displaced ride's
    /// state goes with its stopwatch (issue #677).
    func displaceForNewRide(now: Date) {
        if let displaced = slots.workout {
            recordings?.clearRecording(dayID: displaced.dayId)
            RideDayActions.displace(displaced, now: now, context: context)
        }
        slots.workoutRaw = ""
        slots.rideRaw = ""
    }

    /// What a fresh ride start begins with, beside its stopwatch.
    private struct FreshStart {
        let freeRide: FreeRide.Settings?
        let profile: PowerProfile?
        let startedAt: Date
    }

    /// A fresh start (`fresh`) also starts a fresh timeline and recording and stamps the start
    /// time; resuming the day's own stopwatch (nil) keeps all three.
    private func beginRide(_ day: TrainingDay, state: ActiveWorkoutState, fresh: FreshStart?) {
        if let fresh {
            slots.rideRaw = ActiveRideState(dayId: day.id, freeRide: fresh.freeRide).encoded()
            // A reopened day's earlier recording stays on the day until this ride is saved.
            recordings?.startFreshRecording(dayID: day.id)
            RideDayActions.stampStart(day, at: fresh.startedAt, profile: fresh.profile, context: context)
        }
        slots.workoutRaw = state.encoded()
    }

    // MARK: - Pause and the plan's end

    /// Pause and Resume on the ride screen: a pause of the rider's own, which coming back to
    /// the screen doesn't undo (review R-3).
    func toggleRidePause(dayID: UUID, now: Date) {
        guard let state = stopwatch(of: dayID) else { return }
        slots.workoutRaw = (state.isRunning ? state.paused(at: now, byHand: true) : state.resumed(at: now)).encoded()
    }

    /// Ending the ride freezes the clock first, so the summary and the ride time agree. Returns
    /// whether the ride was running, i.e. whether a cancelled summary lets it run on.
    @discardableResult
    func pauseRideForEnd(dayID: UUID, now: Date) -> Bool {
        guard let state = stopwatch(of: dayID), state.isRunning else { return false }
        slots.workoutRaw = state.paused(at: now, byHand: true).encoded()
        return true
    }

    /// The summary was cancelled after the ride was ended while running: it runs on.
    func resumeRideAfterCancelledEnd(dayID: UUID, now: Date) {
        guard let state = stopwatch(of: dayID), !state.isRunning else { return }
        slots.workoutRaw = state.resumed(at: now).encoded()
    }

    /// Review R-7: the ride stops exactly where its plan (`planned`, the segment lengths in
    /// seconds) ended, as the sensor hub does with the screen locked; a tick that comes late
    /// adds no ride time.
    func pauseRideAtPlanEnd(dayID: UUID, planned: [Int], now: Date) {
        guard let state = stopwatch(of: dayID),
              let ended = RidePlanEnd.paused(
                state, planned: planned, skips: ActiveRideState.skips(in: slots.rideRaw, forDayID: dayID), at: now
              )
        else { return }
        slots.workoutRaw = ended.encoded()
    }

    // MARK: - The ride state

    /// "Skip interval": records a skip at the ride's elapsed time and returns it, for Undo. Nil,
    /// and nothing recorded, while the ride isn't running.
    @discardableResult
    func skipRideInterval(dayID: UUID, now: Date) -> TimeInterval? {
        guard let state = stopwatch(of: dayID), state.isRunning else { return nil }
        let elapsed = state.elapsed(at: now)
        updateRideState(dayID: dayID) { $0.skips.append(elapsed) }
        return elapsed
    }

    /// Review R-4: takes the skip recorded at `elapsed` back. False when no such skip is stored.
    @discardableResult
    func undoRideSkip(dayID: UUID, at elapsed: TimeInterval) -> Bool {
        guard var ride = slots.ride, ride.dayId == dayID, ride.undoSkip(at: elapsed) else { return false }
        slots.rideRaw = ride.encoded()
        return true
    }

    /// The ride screen's heartbeat: the last moment the ride was seen running, the anchor an app
    /// kill heals the stopwatch to.
    func markRideSeenRunning(dayID: UUID, now: Date) {
        guard stopwatch(of: dayID)?.isRunning == true else { return }
        updateRideState(dayID: dayID) { $0.lastSeenRunning = now }
    }

    /// Changes the state of `dayID`'s ride: a skip, the heartbeat, the mode switch, a free
    /// ride's settings, the form hints. Only while that ride holds the stopwatch, since a ride
    /// state exists only beside its own stopwatch; what the slot still holds of another ride is
    /// replaced by a fresh state.
    func updateRideState(dayID: UUID, _ change: (inout ActiveRideState) -> Void) {
        guard stopwatch(of: dayID) != nil else { return }
        var ride = slots.ride.flatMap { $0.dayId == dayID ? $0 : nil } ?? ActiveRideState(dayId: dayID)
        change(&ride)
        slots.rideRaw = ride.encoded()
    }

    // MARK: - End

    /// Saves the ride with what the summary confirmed (`entry`): a live ride with its timeline,
    /// pauses and recording, a ride logged afterwards (`isLive` false) on top of its earlier
    /// result. `profile` resolves a library ride logged without riding it.
    ///
    /// Returns whether the day was saved. Only then the recording, the stopwatch and the ride
    /// state go (review R-2); after a failed save all of them stay and the finish can be tried
    /// again.
    func finishRide(
        _ day: TrainingDay, isLive: Bool, entry: RideDayActions.Entry, profile: PowerProfile?, now: Date
    ) -> Bool {
        let stored = stopwatch(of: day.id)
        let endedAt = stored?.elapsed(at: now) ?? 0
        // A library day logged by hand has no watts on it yet; a free ride's settings become
        // its segments (issue #464).
        if isLive {
            RideDayActions.materializeFreeRide(
                day, settings: ActiveRideState.freeRide(in: slots.rideRaw, forDayID: day.id), endedAt: endedAt
            )
        } else {
            RideDayActions.materializeTemplate(day, profile: profile)
        }
        // The recording up to the ride's end (a last tick can land just past it).
        let recording = (recordings?.recording(for: day.id) ?? RideSamples()).prefix(Int(endedAt.rounded(.up)))
        let origin: RideDayActions.Origin = isLive
            ? .live(
                skips: ActiveRideState.skips(in: slots.rideRaw, forDayID: day.id),
                endedAt: endedAt, startedAt: day.startedAt, samples: recording,
                // Review FIT-1: the pauses, so the FIT file shows them where they happened.
                pauses: RideResult.Pause.ridden(stored?.pauses ?? [], endedAt: endedAt, now: now)
            )
            : .logged(previous: day.rideResult)
        let result = RideDayActions.result(
            planned: day.effectiveRideSegments, origin: origin, entry: entry, now: now,
            brakeSteps: day.rideFormChanges.filter(\.isBrakeStep)
        )
        guard RideDayActions.finish(day, result: result, recording: isLive ? recording : nil, context: context) else {
            return false
        }
        // The file goes only once the day holds the recording. A ride logged by hand while it
        // was under way has no use for its file either.
        recordings?.clearRecording(dayID: day.id)
        clearSlots(of: day.id)
        return true
    }

    /// Throws the started ride away: frees the stopwatch and the ride state where they are this
    /// day's, drops the recording and leaves the day planned.
    func discardRide(_ day: TrainingDay) {
        clearSlots(of: day.id)
        recordings?.clearRecording(dayID: day.id)
        RideDayActions.discardStart(day, context: context)
    }

    /// Skips the ride. One that was under way lets go of the stopwatch, its timeline and its
    /// recording: nothing of a skipped ride may keep the next session from starting.
    func skipRide(_ day: TrainingDay) {
        RideDayActions.skip(day, context: context)
        release(dayID: day.id)
    }
}
