import Foundation
import SwiftData

/// Status changes on a ride day (issues #446, #448): finish it with its result, skip it, or
/// reopen it. Strength days go through `SessionLogStore` instead, so these refuse them. The plan
/// (segments, name, note) is never touched.
public enum RideDayActions {
    /// Stores `result` and marks the day ridden. The day's `durationSeconds` and `startedAt`
    /// mirror the result so the shared strength-day readers (history, calendar) see the ride.
    ///
    /// `recording` is a live ride's sensor recording (issue #449, empty without devices): it
    /// replaces the one the day holds. A logged result passes nil — the day's recording stays
    /// with a recorded result and goes with a manual one, which it no longer matches.
    ///
    /// Returns whether the day was saved — only then may the caller drop the recording's file
    /// and the ride's stopwatch. A failed save puts back what this set on the day (review R-2),
    /// so it stays under way exactly as before and the finish can simply be tried again; the
    /// rest of the context is left alone.
    @discardableResult
    public static func finish(
        _ day: TrainingDay, result: RideResult, recording: RideSamples? = nil, context: ModelContext
    ) -> Bool {
        guard day.isCycling else { return false }
        let before = (
            result: day.rideResultData, samples: day.rideSamplesData, duration: day.durationSeconds,
            startedAt: day.startedAt, status: day.statusRawValue
        )
        day.rideResult = result
        if let recording {
            day.rideSamples = recording.hasValues ? recording : nil
        } else if result.source == .manual {
            day.rideSamples = nil
        }
        day.durationSeconds = result.durationSeconds
        day.startedAt = result.startedAt
        day.status = .completed
        do {
            try context.saveChangesOrThrow()
            return true
        } catch {
            day.rideResultData = before.result
            day.rideSamplesData = before.samples
            day.durationSeconds = before.duration
            day.startedAt = before.startedAt
            day.statusRawValue = before.status
            return false
        }
    }

    /// Marks the ride missed. Clears the day's duration and start like `SessionLogStore.skip`; a
    /// stored result stays so reopening and finishing again starts from it — the export only
    /// reports a result for a ridden day.
    public static func skip(_ day: TrainingDay, context: ModelContext) {
        set(.skipped, on: day, context: context)
    }

    /// Back to planned, e.g. after an accidental finish. Clears the day's duration and start;
    /// the result stays as the starting point of the next finish.
    public static func reopen(_ day: TrainingDay, context: ModelContext) {
        set(.planned, on: day, context: context)
    }

    private static func set(_ status: TrainingDayStatus, on day: TrainingDay, context: ModelContext) {
        guard day.isCycling, day.status != status else { return }
        day.status = status
        day.durationSeconds = nil
        day.startedAt = nil
        context.saveChanges()
    }

    /// Issue #473: "How hard was it?" after the ride: the RPE (1–10, nil = none) and the note,
    /// both kept on the ridden result. A blank note is stored as none.
    public static func setFeedback(rpe: Int?, note: String, on day: TrainingDay, context: ModelContext) {
        guard day.isCycling, var result = day.rideResult else { return }
        result.rpe = rpe.map { Double(min(10, max(1, $0))) }
        result.note = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        guard result != day.rideResult else { return }
        day.rideResult = result
        context.saveChanges()
    }

    /// The day's form chosen before the ride (issue #462). Stored on the day right away, so it
    /// survives the hand-over to the live route; `stampStart` adds the profile values later.
    public static func setForm(_ scaling: DailyScaling, on day: TrainingDay, context: ModelContext) {
        guard day.isCycling, day.status == .planned, day.startedAt == nil else { return }
        day.rideScaling = scaling.isNeutral ? nil : AppliedRideScaling(profile: nil, scaling: scaling)
        context.saveChanges()
    }

    /// A fresh ride start (issue #462): stamps the start time and freezes the profile values the
    /// ride resolves with next to the day's form, so a later profile edit can't move the targets
    /// of a ride already under way.
    public static func stampStart(_ day: TrainingDay, at now: Date, profile: PowerProfile?, context: ModelContext) {
        guard day.isCycling else { return }
        day.startedAt = now
        day.rideFormChanges = []
        let scaling = day.rideScaling?.scaling ?? DailyScaling()
        day.rideScaling = AppliedRideScaling(profile: profile, scaling: scaling)
        // A library day (issue #463) gets its watts now: profile × plan × form, frozen for the ride.
        if let template = day.rideTemplate {
            day.rideSegments = template.resolve(
                profile: profile, scaling: scaling, planPercent: day.effectiveRidePlanPercent
            ).segments
        }
        context.saveChanges()
    }

    /// A started ride thrown away before it was saved: the day stays planned and loses the start
    /// time the ride stamped. A ride started from the Ride tab (#464) is then abandoned and goes
    /// with `RideTabStart.removeAbandoned` once its screen is gone. The chosen form stays for the next try. Its recording lives outside the day (`RideRecordingStore`); a
    /// recording of an earlier, reopened ride stays on the day.
    public static func discardStart(_ day: TrainingDay, context: ModelContext) {
        guard day.isCycling, day.status == .planned, day.startedAt != nil else { return }
        day.startedAt = nil
        // A reopened ride keeps the changes its result was ridden with (issue #468).
        if day.rideResult == nil { day.rideFormChanges = [] }
        // A library day (issue #463) goes back to its template, so the next start resolves anew.
        // A day ridden before (reopened) keeps the segments its result refers to.
        if day.rideTemplate != nil, day.rideResult == nil { day.rideSegments = [] }
        context.saveChanges()
    }

    /// What a ride's take-over did to the session that held the stopwatch.
    nonisolated public enum Displaced: Equatable, Sendable {
        /// A ride: back to planned like a discarded start (review R-11). Its recording file is
        /// the caller's to drop.
        case ride
        /// A strength day: its time is kept on the day, as when another strength day takes over.
        case strengthBanked
        /// The holder is gone or already resolved: nothing to keep.
        case nothing
    }

    /// A ride takes the stopwatch from the session `displaced` belongs to, after the take-over
    /// prompt. A ride that held it goes back to planned like a discarded start, as the prompt said
    /// (review R-11), so it doesn't stay half-started. A strength day keeps its time: it is banked on the still planned day exactly as when another strength day takes
    /// over (`SessionLogStore.bankDisplacedStopwatch`, issue #409), so its next set or its
    /// Finish picks it up again. Its logged sets were never at risk.
    @discardableResult
    public static func displace(_ displaced: ActiveWorkoutState, now: Date, context: ModelContext) -> Displaced {
        let days = (try? context.fetch(FetchDescriptor<TrainingDay>())) ?? []
        guard let day = days.first(where: { $0.id == displaced.dayId }) else { return .nothing }
        if day.isCycling {
            guard day.status == .planned, day.startedAt != nil else { return .nothing }
            discardStart(day, context: context)
            return .ride
        }
        let banked = SessionLogStore.bankDisplacedStopwatch(displaced, onto: day, now: now, context: context)
        return banked == nil ? .nothing : .strengthBanked
    }

    /// Whether a ride taking the stopwatch from `holder` leaves the holder's time intact: true
    /// for a still planned strength day, so the take-over prompt can say so.
    public static func takeOverKeepsTime(of holder: TrainingDay?) -> Bool {
        guard let holder else { return false }
        return !holder.isCycling && holder.status == .planned
    }

    /// Issue #468: the rider took the hint during the ride: from `segment` on the power targets
    /// move by `percent`, recorded with the ride time `second`. Only while the ride is under way.
    public static func changeForm(
        by percent: Int, from segment: Int, at second: Int, on day: TrainingDay, context: ModelContext
    ) {
        guard day.isCycling, day.status == .planned, day.startedAt != nil, percent != 0 else { return }
        day.rideFormChanges.append(RideFormChange(segment: segment, second: second, percent: percent))
        context.saveChanges()
    }

    /// Issue #852: a step of the heart-rate brake (or, #936, of the heart-rate hold): segment
    /// `segment`'s targets move by `watts`, taken at ride second `second`. Only while the ride is
    /// under way.
    public static func brake(
        by watts: Int, in segment: Int, at second: Int, on day: TrainingDay, context: ModelContext
    ) {
        guard day.isCycling, day.status == .planned, day.startedAt != nil, watts != 0 else { return }
        day.rideFormChanges.append(RideFormChange(segment: segment, second: second, percent: 0, watts: watts))
        context.saveChanges()
    }

    /// Issue #852: one check of the heart-rate brake at `position`: a step (or a carried cut) is
    /// stored on the day, the floor notice is marked as shown. Returns the brake's memory after it
    /// and whether the targets changed, so the trainer follows at once.
    public static func checkBrake(
        at position: HeartRateBrake.Position, reading: (samples: RideSamples, profile: PowerProfile?),
        on day: TrainingDay, memory: HeartRateBrake.Memory, context: ModelContext
    ) -> (memory: HeartRateBrake.Memory, changed: Bool) {
        guard let action = HeartRateBrake.action(
            at: position, samples: reading.samples, profile: reading.profile, changes: day.rideFormChanges,
            memory: memory, holdSegments: HeartRateControl.holdSegments(day.rideSegmentsBeforeBrake)
        ) else { return (memory, false) }
        var memory = memory
        if action == .floorReached {
            memory.floorNoticeShown = true
            return (memory, false)
        }
        let before = day.rideFormChanges.count
        brake(by: action.watts, in: position.index, at: position.second, on: day, context: context)
        guard day.rideFormChanges.count > before else { return (memory, false) }
        memory.lastStepSecond = position.second
        return (memory, true)
    }

    /// Issue #852: a skip taken back puts the ride into an earlier segment again; a cut already
    /// carried into a later segment goes, so it is carried afresh once that segment starts.
    /// Returns whether a step went.
    @discardableResult
    public static func dropBrakeSteps(after segment: Int, on day: TrainingDay, context: ModelContext) -> Bool {
        let kept = day.rideFormChanges.filter { !($0.isBrakeStep && $0.segment > segment) }
        guard kept.count != day.rideFormChanges.count else { return false }
        day.rideFormChanges = kept
        context.saveChanges()
        return true
    }

    /// Issue #852: the athlete switched the brake off for the ride: segment `segment` returns to
    /// its plan and no step follows. Returns the memory after it and whether the targets changed.
    public static func switchBrakeOff(
        in segment: Int, at second: Int, on day: TrainingDay, memory: HeartRateBrake.Memory,
        context: ModelContext
    ) -> (memory: HeartRateBrake.Memory, changed: Bool) {
        var memory = memory
        memory.isOff = true
        let cut = HeartRateBrake.cut(in: day.rideFormChanges, segment: segment)
        guard cut != 0 else { return (memory, false) }
        let before = day.rideFormChanges.count
        brake(by: -cut, in: segment, at: second, on: day, context: context)
        return (memory, day.rideFormChanges.count > before)
    }

    /// Issue #936: one check of the heart-rate hold at `position`, the reading's `gap` seconds of
    /// clock time after the last check (nil: the first since the screen came up): a step is
    /// stored on the day, the floor notice is marked as shown. Returns the hold's memory after it
    /// and whether the targets changed, so the trainer follows at once.
    public static func checkHold(
        at position: HeartRateControl.Position,
        reading: HeartRateHold.Reading,
        on day: TrainingDay, memory: HeartRateHold.Memory, context: ModelContext
    ) -> (memory: HeartRateHold.Memory, changed: Bool) {
        guard HeartRateHold.applies(
            to: position.planned, mode: position.mode, profile: reading.profile, memory: memory
        ) else { return (memory, false) }
        var memory = memory.resuming(after: reading.gap, at: position.second)
        guard let action = HeartRateHold.action(
            at: position, samples: reading.samples, profile: reading.profile, changes: day.rideFormChanges,
            memory: memory
        ) else { return (memory, false) }
        if action == .floorReached {
            memory.floorNoticeShown = true
            return (memory, false)
        }
        let before = day.rideFormChanges.count
        brake(by: action.watts, in: position.index, at: position.second, on: day, context: context)
        guard day.rideFormChanges.count > before else { return (memory, false) }
        memory.lastStepSecond = position.second
        return (memory, true)
    }

    /// Issue #936: the athlete switched the hold off for the ride: the running segment keeps the
    /// target it was held at and no step follows.
    public static func switchHoldOff(memory: HeartRateHold.Memory) -> HeartRateHold.Memory {
        var memory = memory
        memory.isOff = true
        return memory
    }

    /// A library day logged without riding it in the app (issue #463): its watts are written out
    /// from `profile` and the chosen form first, so the result has segments to refer to.
    public static func materializeTemplate(_ day: TrainingDay, profile: PowerProfile?) {
        guard day.rideSegments.isEmpty, let template = day.rideTemplate else { return }
        day.rideSegments = template.resolve(
            profile: profile, scaling: day.rideScaling?.scaling ?? DailyScaling(),
            planPercent: day.effectiveRidePlanPercent
        ).segments
    }

    /// A free ride being saved (issue #464): its logged settings become the day's segments,
    /// so the result, the FIT laps and the export show what was ridden at which setting.
    /// Without stored settings (lost after an app kill) the ride counts as ridden free.
    public static func materializeFreeRide(
        _ day: TrainingDay, settings: FreeRide.Settings?, endedAt: TimeInterval
    ) {
        guard day.isFreeRide else { return }
        let ridden = settings ?? FreeRide.Settings(start: FreeRide.Setting(
            mode: .free, ergWatts: FreeRide.fallbackErgWatts, resistancePercent: FreeRide.defaultResistancePercent
        ))
        let name = day.rideName.isEmpty ? "Free ride" : day.rideName
        day.rideSegments = FreeRide.segments(ridden, endedAt: endedAt, name: name)
    }

    /// The values the rider confirms in the summary.
    nonisolated public struct Entry: Equatable, Sendable {
        public var durationSeconds: TimeInterval
        public var avgPower: Double?
        public var avgHeartRate: Double?
        public var rpe: Double?

        public init(
            durationSeconds: TimeInterval, avgPower: Double? = nil, avgHeartRate: Double? = nil, rpe: Double? = nil
        ) {
            self.durationSeconds = durationSeconds
            self.avgPower = avgPower
            self.avgHeartRate = avgHeartRate
            self.rpe = rpe
        }
    }

    /// How the ride being saved was ridden.
    nonisolated public enum Origin: Equatable, Sendable {
        /// Ridden in the app: the stored skips and the ride's elapsed time at the end, and when
        /// it started.
        /// `samples` is the sensor recording (issue #449), empty without devices.
        /// `pauses` (review FIT-1) are the ride's pauses on its ridden time, kept on the result.
        case live(
            skips: [TimeInterval], endedAt: TimeInterval, startedAt: Date?, samples: RideSamples = RideSamples(),
            pauses: [RideResult.Pause] = []
        )
        /// Logged afterwards, possibly correcting an earlier result.
        case logged(previous: RideResult?)
    }

    /// The result to store for `entry`. A live ride gets its per-segment times from the
    /// timeline and, with devices, its measured figures. A logged correction keeps the earlier
    /// result's segments and times as long as the duration is unchanged; otherwise (or without an
    /// earlier result) it has no segments and ends `now`. A recorded result (issue #449) is never
    /// replaced by a correction: it keeps its measurements, segments and recording and takes the
    /// new RPE and, when changed, the new duration (ending that long after its start).
    ///
    /// Issue #852: `brakeSteps` are the heart-rate brake's steps, so a live ride's time in target
    /// judges each second against the target in force then.
    public static func result(
        planned: [RideSegment], origin: Origin, entry: Entry, now: Date, brakeSteps: [RideFormChange] = []
    ) -> RideResult {
        let duration = entry.durationSeconds
        switch origin {
        case let .live(skips, endedAt, startedAt, samples, pauses):
            var result = RideResult(
                source: .manual, startedAt: startedAt ?? now.addingTimeInterval(-duration), finishedAt: now,
                durationSeconds: duration, avgPower: entry.avgPower, avgHeartRate: entry.avgHeartRate,
                rpe: entry.rpe,
                segments: RideTimeline.segmentResults(planned: planned.map(\.seconds), skips: skips, endedAt: endedAt)
            )
            result.applyMeasurements(
                samples.prefix(Int(endedAt.rounded(.up))),
                spans: RideMetrics.spans(planned: planned.map(\.seconds), skips: skips, endedAt: endedAt),
                planned: planned, brakeSteps: brakeSteps
            )
            if !pauses.isEmpty { result.pauses = pauses }
            return result
        case let .logged(previous):
            if let previous, previous.source == .trainer {
                var kept = previous
                if abs(previous.durationSeconds - duration) >= 1 {
                    kept.durationSeconds = duration
                    kept.finishedAt = previous.startedAt.addingTimeInterval(duration)
                }
                kept.rpe = entry.rpe
                return kept
            }
            if let previous, abs(previous.durationSeconds - duration) < 1 {
                var kept = previous
                kept.avgPower = entry.avgPower
                kept.avgHeartRate = entry.avgHeartRate
                kept.rpe = entry.rpe
                return kept
            }
            return RideResult(
                source: .manual, startedAt: now.addingTimeInterval(-duration), finishedAt: now,
                durationSeconds: duration, avgPower: entry.avgPower, avgHeartRate: entry.avgHeartRate,
                rpe: entry.rpe
            )
        }
    }
}
