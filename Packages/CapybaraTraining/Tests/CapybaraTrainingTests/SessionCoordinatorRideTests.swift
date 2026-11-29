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

        #expect(!bench.flow.startRide(second, freeRide: nil, profile: nil, now: Self.after(60)))
        #expect(bench.slots.workoutRaw == stopwatch)
        #expect(bench.slots.rideRaw == timeline)
        #expect(second.startedAt == nil)

        bench.flow.takeOverAndStartRide(second, freeRide: nil, profile: nil, now: Self.after(60))
        #expect(bench.slots.workout?.dayId == second.id)
        #expect(bench.elapsed(at: 70) == 10)
        #expect(bench.slots.ride == ActiveRideState(dayId: second.id))
        #expect(second.startedAt == Self.after(60))
        // The displaced ride is back to planned, as the prompt said, and its file is gone.
        #expect(first.startedAt == nil)
        #expect(first.status == .planned)
        #expect(bench.recordings.files.isEmpty)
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
