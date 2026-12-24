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
    /// is saved as ridden with what it recorded (issue #1058), as the prompt said; a strength
    /// day keeps its time (`displace`). When the held ride can't be saved, nothing changes and
    /// the new ride doesn't start (`.saveFailed`), so the held one is never lost.
    @discardableResult
    func takeOverAndStartRide(
        _ day: TrainingDay, freeRide: FreeRide.Settings?, profile: PowerProfile?, now: Date
    ) -> RideDayActions.TakeOverOutcome {
        var outcome = RideDayActions.TakeOverOutcome.displaced
        if let displaced = slots.workout, displaced.dayId != day.id {
            outcome = displace(displaced, now: now)
            if outcome == .saveFailed { return outcome }
        }
        beginRide(
            day, state: .running(dayId: day.id, startedAt: now),
            fresh: FreshStart(freeRide: freeRide, profile: profile, startedAt: now)
        )
        return outcome
    }

    /// The Ride tab's take-over prompt, confirmed before the new ride's day exists: the session
    /// that holds the stopwatch gives it up as in `takeOverAndStartRide`, and a displaced ride's
    /// state goes with its stopwatch (issue #677). After `.saveFailed` nothing changed and the
    /// caller doesn't start the new ride.
    @discardableResult
    func displaceForNewRide(now: Date) -> RideDayActions.TakeOverOutcome {
        var outcome = RideDayActions.TakeOverOutcome.displaced
        if let displaced = slots.workout {
            outcome = displace(displaced, now: now)
            if outcome == .saveFailed { return outcome }
        }
        slots.workoutRaw = ""
        slots.rideRaw = ""
        return outcome
    }

    /// The session that held the stopwatch (`displaced`) gives it up to a new ride. Issue #1058:
    /// a ride under way for at least `RideDayActions.displacedRideKeptFrom` is saved as ridden,
    /// like its own Finish, with its recording and ended where its stopwatch stopped
    /// (`RideDayActions.rideEnd`), so an interrupted ride (an app that was ended, then a
    /// new start) is never lost. A shorter one goes back to planned with its file (review R-11);
    /// a strength day keeps its time (`RideDayActions.displace`).
    ///
    /// Issue #1112: a reopened ride ridden again for less than its saved result gets that result
    /// back instead (`RideDayActions.takeOverKeepsEarlierRide`), so a short new start never
    /// replaces a longer ride. A store that can't be read changes nothing (`.saveFailed`), so
    /// the held ride is never thrown away for a read error.
    private func displace(_ displaced: ActiveWorkoutState, now: Date) -> RideDayActions.TakeOverOutcome {
        let holder: TrainingDay?
        do {
            holder = try Self.day(id: displaced.dayId, in: context)
        } catch {
            return .saveFailed
        }
        let reopened = slots.ride.flatMap { $0.dayId == displaced.dayId ? $0.reopened : nil }
        if let holder, RideDayActions.takeOverKeepsEarlierRide(of: holder, stopwatch: displaced, now: now) {
            guard RideDayActions.restoreEarlierRide(holder, reopened: reopened, context: context) else {
                return .saveFailed
            }
            recordings?.clearRecording(dayID: displaced.dayId)
            clearSlots(of: displaced.dayId)
            return .savedRide
        }
        if let holder, RideDayActions.takeOverSavesRide(of: holder, stopwatch: displaced, now: now) {
            let endedAt = RideDayActions.rideEnd(displaced, now: now)
            let ridden = displaced.elapsed(at: endedAt)
            let saved = finishRide(
                holder, isLive: true, entry: RideDayActions.Entry(durationSeconds: ridden), profile: nil, now: endedAt
            )
            return saved ? .savedRide : .saveFailed
        }
        recordings?.clearRecording(dayID: displaced.dayId)
        RideDayActions.displace(displaced, now: now, reopened: reopened, context: context)
        return .displaced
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
            var ride = ActiveRideState(dayId: day.id, freeRide: fresh.freeRide)
            // Issue #1112: what a reopened day held, given back when this ride is discarded or
            // taken over shorter than its saved result.
            ride.reopened = RideDayActions.reopenedBeforeStart(day)
            slots.rideRaw = ride.encoded()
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
    ///
    /// Issue #1112: a live ride ends where its stopwatch stopped (`RideDayActions.rideEnd`), not
    /// when the summary is saved, so the calendar, the FIT file and the import of the same ride
    /// from a bike computer see the ride as it was ridden.
    func finishRide(
        _ day: TrainingDay, isLive: Bool, entry: RideDayActions.Entry, profile: PowerProfile?, now: Date
    ) -> Bool {
        let stored = stopwatch(of: day.id)
        let endedAt = stored?.elapsed(at: now) ?? 0
        let finishedAt = isLive
            ? stored.map { RideDayActions.rideEnd($0, now: now) } ?? now
            : loggedEnd(of: day, duration: entry.durationSeconds, now: now)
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
            planned: day.effectiveRideSegments, origin: origin, entry: entry, now: finishedAt,
            brakeSteps: day.rideFormChanges.filter(\.isBrakeStep), effortShifts: day.rideEffortShifts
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

    /// Issue #1116 (review F5): a ride logged by hand lies on its own day, at the start of the
    /// ride imported for that day when there is one (`HandLoggedRide.matching`), so the two are
    /// one ride.
    private func loggedEnd(of day: TrainingDay, duration: TimeInterval, now: Date) -> Date {
        let known = (try? ActivityImport.knownActivities(in: context)) ?? []
        let imported = HandLoggedRide.matching(day: day.date, duration: duration, in: known)
        return RideDayActions.loggedEnd(of: day, duration: duration, imported: imported, now: now)
    }

    /// Throws the started ride away: frees the stopwatch and the ride state where they are this
    /// day's, drops the recording and leaves the day planned.
    ///
    /// Issue #1112: a reopened ride gets back the targets and form changes its saved result was
    /// ridden with.
    func discardRide(_ day: TrainingDay) {
        let reopened = slots.ride.flatMap { $0.dayId == day.id ? $0.reopened : nil }
        clearSlots(of: day.id)
        recordings?.clearRecording(dayID: day.id)
        RideDayActions.discardStart(day, restoring: reopened, context: context)
    }

    /// Issue #1112: whether the ride page's "Log ride" is offered: a planned ride that isn't
    /// under way. One under way is ended on its own screen ("Back to ride"), where its summary
    /// keeps the recording; a log by hand would throw it away.
    func offersLogRide(_ day: TrainingDay) -> Bool {
        day.isCycling && day.status == .planned && !day.isFreeRide && stopwatch(of: day.id) == nil
    }

    /// Skips the ride. One that was under way lets go of the stopwatch, its timeline and its
    /// recording: nothing of a skipped ride may keep the next session from starting.
    func skipRide(_ day: TrainingDay) {
        RideDayActions.skip(day, context: context)
        release(dayID: day.id)
    }
}
