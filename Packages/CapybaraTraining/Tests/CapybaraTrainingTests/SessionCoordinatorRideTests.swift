import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The ride screens' steps around the stopwatch slot (`SessionCoordinator`, issue #676). The
/// session walk plays their sequences against its rules; these pin what each step writes.
@Suite("SessionCoordinator: ride")
@MainActor
struct SessionCoordinatorRideTests {

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// The coordinator over slots and recordings in memory. No test here stages a draft, so the
    /// draft store's defaults are never written.
    private struct Bench {
        let slots = WalkSlots()
        let recordings = WalkRecordings()
        let context: ModelContext

        var flow: SessionCoordinator {
            SessionCoordinator(slots: slots, recordings: recordings, context: context)
        }

        func ride(_ seconds: [Int] = [300, 600]) -> TrainingDay {
            let day = TrainingDay()
            day.sessionType = .cycling
            day.rideSegments = seconds.enumerated().map {
                RideSegment(name: "Segment \($0.offset + 1)", seconds: $0.element, mode: .free)
            }
            context.insert(day)
            context.saveChanges()
            return day
        }

        func elapsed(at seconds: TimeInterval) -> TimeInterval? {
            slots.workout?.elapsed(at: SessionCoordinatorRideTests.after(seconds))
        }
    }

    // MARK: - Start

    @Test("Start ride on a free slot starts the stopwatch and a fresh timeline and stamps the start")
    func sr_4a61786b_ak_ndz4_startsOnFreeSlot() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        // A file left by an earlier attempt.
        bench.recordings.files = [day.id]

        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))
        #expect(bench.slots.workout?.dayId == day.id)
        #expect(bench.slots.workout?.isRunning == true)
        #expect(bench.elapsed(at: 30) == 30)
        #expect(bench.slots.ride == ActiveRideState(dayId: day.id))
        #expect(day.startedAt == Self.start)
        #expect(bench.recordings.files.isEmpty)
    }

    @Test("Start ride on the day's own paused stopwatch runs on and keeps timeline and start")
    func sr_4a61786b_ak_ndz4_resumesOwnStopwatch() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))
        #expect(bench.flow.skipRideInterval(dayID: day.id, now: Self.after(60)) == 60)
        bench.flow.toggleRidePause(dayID: day.id, now: Self.after(90))
        #expect(bench.slots.workout?.pausedByHand == true)

        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.after(200)))
        #expect(bench.slots.workout?.isRunning == true)
        #expect(bench.elapsed(at: 210) == 100)
        #expect(bench.slots.ride?.skips == [60])
        #expect(day.startedAt == Self.start)
    }

    @Test("A free ride starts with the settings chosen before the start beside its stopwatch")
    func sr_4a61786b_ak_ndz4_freeRideStartsWithItsSettings() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideOrigin = .free
        bench.context.insert(day)
        bench.context.saveChanges()
        let settings = FreeRide.Settings(start: FreeRide.Setting(mode: .erg, ergWatts: 150, resistancePercent: 20))

        #expect(bench.flow.startRide(day, freeRide: settings, profile: nil, now: Self.start))
        #expect(bench.slots.ride?.freeRide == settings)
    }

    @Test("Another ride that holds the stopwatch is only replaced by the confirmed take-over")
    func sr_4a61786b_ak_mw1s_takesOverFromRide() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let first = bench.ride()
        let second = bench.ride()
        #expect(bench.flow.startRide(first, freeRide: nil, profile: nil, now: Self.start))
        bench.recordings.files = [first.id]
        let stopwatch = bench.slots.workoutRaw
        let timeline = bench.slots.rideRaw

        #expect(!bench.flow.startRide(second, freeRide: nil, profile: nil, now: Self.after(30)))
        #expect(bench.slots.workoutRaw == stopwatch)
        #expect(bench.slots.rideRaw == timeline)
        #expect(second.startedAt == nil)

        // Under a minute: the prompt doesn't promise to save it.
        #expect(!RideDayActions.takeOverSavesRide(of: first, stopwatch: bench.slots.workout, now: Self.after(30)))
        #expect(bench.flow.takeOverAndStartRide(second, freeRide: nil, profile: nil, now: Self.after(30)) == .displaced)
        #expect(bench.slots.workout?.dayId == second.id)
        #expect(bench.elapsed(at: 40) == 10)
        #expect(bench.slots.ride == ActiveRideState(dayId: second.id))
        #expect(second.startedAt == Self.after(30))
        // The displaced ride ran under a minute: back to planned, and its file is gone.
        #expect(first.startedAt == nil)
        #expect(first.status == .planned)
        #expect(bench.recordings.files.isEmpty)
    }

    @Test("Issue #1058: a ride left open after the app was ended is saved as ridden when another ride takes over")
    func sr_4a61786b_ak_fhjw_takeOverSavesInterruptedRide() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let recordings = SampleRecordings()
        let flow = SessionCoordinator(slots: bench.slots, recordings: recordings, context: bench.context)
        let first = bench.ride([300, 600])
        let second = bench.ride()
        #expect(flow.startRide(first, freeRide: nil, profile: nil, now: Self.start))
        // Ten minutes ridden, then the app was ended: the launch stopped the stopwatch at the
        // ride's last sign of life, and the file holds what was recorded.
        bench.slots.workoutRaw = try #require(bench.slots.workout).paused(at: Self.after(600)).encoded()
        recordings.samples[first.id] = Self.recorded(seconds: 600, watts: 180)

        // The next day the athlete starts another ride; the prompt says the open one is saved.
        let next = Self.after(86_400)
        #expect(!flow.startRide(second, freeRide: nil, profile: nil, now: next))
        #expect(RideDayActions.takeOverSavesRide(of: first, stopwatch: bench.slots.workout, now: next))
        #expect(flow.takeOverAndStartRide(second, freeRide: nil, profile: nil, now: next) == .savedRide)

        #expect(first.status == .completed)
        #expect(first.durationSeconds == 600)
        let result = try #require(first.rideResult)
        #expect(result.startedAt == Self.start)
        #expect(result.finishedAt == Self.after(600))
        #expect(result.durationSeconds == 600)
        #expect(first.rideSamples?.count == 600)
        #expect(recordings.samples[first.id] == nil)
        // The new ride runs on a fresh stopwatch of its own.
        #expect(bench.slots.workout?.dayId == second.id)
        #expect(bench.slots.workout?.isRunning == true)
        #expect(bench.slots.ride == ActiveRideState(dayId: second.id))
        #expect(second.startedAt == next)
    }

    @Test("Issue #1058: the Ride tab's take-over saves an interrupted ride as ridden too")
    func sr_4a61786b_ak_fhjw_rideTabTakeOverSavesInterruptedRide() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))
        bench.recordings.files = [day.id]

        // Still running when the take-over comes (picked up at launch and ridden on).
        #expect(bench.flow.displaceForNewRide(now: Self.after(90)) == .savedRide)
        #expect(day.status == .completed)
        #expect(day.durationSeconds == 90)
        #expect(day.rideResult?.finishedAt == Self.after(90))
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)
    }

    @Test("Issue #1058: a ride saved by a take-over keeps its pauses and ends where it stopped")
    func sr_4a61786b_ak_fhjw_savedRideKeepsItsPauses() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let first = bench.ride([1_200])
        let second = bench.ride()
        #expect(bench.flow.startRide(first, freeRide: nil, profile: nil, now: Self.start))
        bench.flow.toggleRidePause(dayID: first.id, now: Self.after(300))
        bench.flow.toggleRidePause(dayID: first.id, now: Self.after(360))
        bench.flow.toggleRidePause(dayID: first.id, now: Self.after(500))

        let stopwatch = bench.slots.workout
        #expect(RideDayActions.takeOverSavesRide(of: first, stopwatch: stopwatch, now: Self.after(4_000)))
        // Another day's stopwatch says nothing about this ride.
        #expect(!RideDayActions.takeOverSavesRide(of: second, stopwatch: stopwatch, now: Self.after(4_000)))
        bench.flow.takeOverAndStartRide(second, freeRide: nil, profile: nil, now: Self.after(4_000))
        #expect(first.status == .completed)
        #expect(first.durationSeconds == 440)
        let result = try #require(first.rideResult)
        #expect(result.finishedAt == Self.after(500))
        #expect(result.pauses == [RideResult.Pause(start: 300, seconds: 60)])
    }

    @Test("A strength day whose stopwatch a ride takes over keeps its time on the day")
    func sr_4a61786b_ak_mw1s_takesOverFromStrengthDay() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let strength = TrainingDay()
        strength.startedAt = Self.start
        bench.context.insert(strength)
        bench.context.saveChanges()
        let day = bench.ride()
        bench.slots.workoutRaw = ActiveWorkoutState.running(dayId: strength.id, startedAt: Self.start)
            .paused(at: Self.after(600)).encoded()

        #expect(!bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.after(900)))
        bench.flow.takeOverAndStartRide(day, freeRide: nil, profile: nil, now: Self.after(900))
        #expect(strength.durationSeconds == 600)
        #expect(strength.status == .planned)
        #expect(bench.slots.workout?.dayId == day.id)
    }

    @Test("The Ride tab's take-over leaves neither stopwatch nor timeline of the displaced ride (#677)")
    func sr_4a61786b_ak_mw1s_rideTabTakeOverClearsBothSlots() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))
        bench.recordings.files = [day.id]

        bench.flow.displaceForNewRide(now: Self.after(30))
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)
        #expect(day.startedAt == nil)
        #expect(day.status == .planned)
    }

    // MARK: - The ride state

    @Test("A ride that doesn't hold the stopwatch can't touch the ride state (#677)")
    func sr_4a61786b_ak_mw1s_onlyTheHolderWritesTheRideState() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let riding = bench.ride()
        let other = bench.ride()
        #expect(bench.flow.startRide(riding, freeRide: nil, profile: nil, now: Self.start))
        #expect(bench.flow.skipRideInterval(dayID: riding.id, now: Self.after(60)) == 60)
        let timeline = bench.slots.rideRaw

        bench.flow.updateRideState(dayID: other.id) { $0.skips.append(5) }
        bench.flow.markRideSeenRunning(dayID: other.id, now: Self.after(70))
        #expect(bench.flow.skipRideInterval(dayID: other.id, now: Self.after(70)) == nil)
        #expect(!bench.flow.undoRideSkip(dayID: other.id, at: 60))
        bench.flow.toggleRidePause(dayID: other.id, now: Self.after(70))
        #expect(bench.slots.rideRaw == timeline)
        #expect(bench.slots.workout?.isRunning == true)
    }

    @Test("A skip is recorded while the ride runs and Undo takes it back")
    func sr_4a61786b_ak_n8ww_skipAndUndo() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))
        bench.flow.markRideSeenRunning(dayID: day.id, now: Self.after(10))
        #expect(bench.slots.ride?.lastSeenRunning == Self.after(10))

        #expect(bench.flow.skipRideInterval(dayID: day.id, now: Self.after(60)) == 60)
        #expect(bench.slots.ride?.skips == [60])
        #expect(bench.flow.undoRideSkip(dayID: day.id, at: 60))
        #expect(bench.slots.ride?.skips == [])
        #expect(!bench.flow.undoRideSkip(dayID: day.id, at: 60))

        // Paused: no skip, no heartbeat.
        bench.flow.toggleRidePause(dayID: day.id, now: Self.after(90))
        #expect(bench.flow.skipRideInterval(dayID: day.id, now: Self.after(100)) == nil)
        bench.flow.markRideSeenRunning(dayID: day.id, now: Self.after(100))
        #expect(bench.slots.ride?.lastSeenRunning == Self.after(10))
    }

    // MARK: - End

    @Test("The plan's end pauses the ride where the plan ran out, not where the tick came")
    func sr_8b27212f_ak_n3x8_pausesAtPlanEnd() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride([300, 600])
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))

        bench.flow.pauseRideAtPlanEnd(dayID: day.id, planned: [300, 600], now: Self.after(100))
        #expect(bench.slots.workout?.isRunning == true)

        bench.flow.pauseRideAtPlanEnd(dayID: day.id, planned: [300, 600], now: Self.after(1_000))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.slots.workout?.pausedByHand == true)
        #expect(bench.elapsed(at: 2_000) == 900)
    }

    @Test("Ending freezes the ride; a cancelled summary lets it run on, a saved one frees everything")
    func sr_4a61786b_ak_n8ww_endCancelAndSave() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))

        #expect(bench.flow.pauseRideForEnd(dayID: day.id, now: Self.after(100)))
        #expect(bench.slots.workout?.isRunning == false)
        bench.flow.resumeRideAfterCancelledEnd(dayID: day.id, now: Self.after(130))
        #expect(bench.slots.workout?.isRunning == true)
        #expect(bench.elapsed(at: 130) == 100)

        #expect(bench.flow.pauseRideForEnd(dayID: day.id, now: Self.after(230)))
        // Ended again while paused: it wasn't running, so a cancel would leave it paused.
        #expect(!bench.flow.pauseRideForEnd(dayID: day.id, now: Self.after(240)))
        bench.recordings.files = [day.id]
        let saved = bench.flow.finishRide(
            day, isLive: true, entry: RideDayActions.Entry(durationSeconds: 200), profile: nil, now: Self.after(250)
        )
        #expect(saved)
        #expect(day.status == .completed)
        #expect(day.rideResult?.durationSeconds == 200)
        #expect(day.durationSeconds == 200)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)
    }

    @Test("A ride logged by hand leaves another ride's stopwatch and timeline alone")
    func sr_4a61786b_ak_n8ww_loggingByHandKeepsTheOtherRide() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let riding = bench.ride()
        let logged = bench.ride()
        #expect(bench.flow.startRide(riding, freeRide: nil, profile: nil, now: Self.start))
        let stopwatch = bench.slots.workoutRaw
        let timeline = bench.slots.rideRaw

        let saved = bench.flow.finishRide(
            logged, isLive: false, entry: RideDayActions.Entry(durationSeconds: 900), profile: nil,
            now: Self.after(50)
        )
        #expect(saved)
        #expect(logged.status == .completed)
        #expect(bench.slots.workoutRaw == stopwatch)
        #expect(bench.slots.rideRaw == timeline)
    }

    @Test("Discarding a started ride frees its slots and leaves the day planned")
    func sr_4a61786b_ak_n8ww_discard() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let day = bench.ride()
        #expect(bench.flow.startRide(day, freeRide: nil, profile: nil, now: Self.start))
        bench.recordings.files = [day.id]

        bench.flow.discardRide(day)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)
        #expect(day.status == .planned)
        #expect(day.startedAt == nil)
    }

    @Test("Skipping a ride that is under way lets go of what it held, never of another ride's")
    func sr_4a61786b_ak_n8ww_skip() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let riding = bench.ride()
        let other = bench.ride()
        #expect(bench.flow.startRide(riding, freeRide: nil, profile: nil, now: Self.start))
        bench.recordings.files = [riding.id]
        let stopwatch = bench.slots.workoutRaw

        bench.flow.skipRide(other)
        #expect(other.status == .skipped)
        #expect(bench.slots.workoutRaw == stopwatch)
        #expect(bench.recordings.files == [riding.id])

        bench.flow.skipRide(riding)
        #expect(riding.status == .skipped)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)
    }
}

// MARK: - Recordings with values (issue #1058)

extension SessionCoordinatorRideTests {
    /// `seconds` of recording at `watts`.
    static func recorded(seconds: Int, watts: Double) -> RideSamples {
        var samples = RideSamples()
        for second in 0..<seconds {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: watts, source: .pedals),
                cadence: nil, heartRate: nil
            )
        }
        return samples
    }

    /// Recordings that hold samples, as the sensor hub's files do.
    final class SampleRecordings: RideRecordings {
        var samples: [UUID: RideSamples] = [:]

        func recording(for dayID: UUID) -> RideSamples { samples[dayID] ?? RideSamples() }
        func startFreshRecording(dayID: UUID) { samples[dayID] = nil }
        func clearRecording(dayID: UUID) { samples[dayID] = nil }
    }
}
