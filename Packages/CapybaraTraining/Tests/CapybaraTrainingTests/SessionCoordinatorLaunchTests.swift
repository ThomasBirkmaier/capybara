import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// What the app does around the stopwatch slot without a session screen asking for it
/// (`SessionCoordinator`'s route and launch, `RideRecordingFlow`, issue #676). The session walk
/// plays their sequences against its rules; these pin what each step writes.
@Suite("SessionCoordinator: route, launch and the hub's writes")
@MainActor
struct SessionCoordinatorLaunchTests {

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// The coordinator and the hub's flow over slots and recordings in memory and drafts of
    /// their own.
    private struct Bench {
        let slots = WalkSlots()
        let recordings = WalkRecordings()
        let context: ModelContext
        let defaults: UserDefaults
        private let suiteName = "SessionCoordinatorLaunch-\(UUID().uuidString)"

        init(context: ModelContext) throws {
            self.context = context
            defaults = try #require(UserDefaults(suiteName: suiteName))
        }

        func close() {
            defaults.removePersistentDomain(forName: suiteName)
        }

        var drafts: SessionDraftStore { SessionDraftStore(defaults: defaults) }

        var flow: SessionCoordinator {
            SessionCoordinator(slots: slots, recordings: recordings, drafts: drafts, context: context)
        }

        var recording: RideRecordingFlow { RideRecordingFlow(slots: slots) }

        func ride() -> TrainingDay {
            let day = TrainingDay()
            day.sessionType = .cycling
            day.rideSegments = [RideSegment(name: "Work", seconds: 600, mode: .free)]
            context.insert(day)
            context.saveChanges()
            return day
        }

        /// A strength day; `loggedAt` logs its one set at that moment.
        func strengthDay(loggedAt: Date? = nil) -> TrainingDay {
            let day = TrainingDay()
            context.insert(day)
            let planned = PlannedExercise()
            planned.day = day
            context.insert(planned)
            if let loggedAt {
                let set = LoggedSet()
                set.exercise = planned
                set.completedAt = loggedAt
                context.insert(set)
            }
            context.saveChanges()
            return day
        }

        /// The stopwatch of `day`, running since the start.
        @discardableResult
        func run(_ day: TrainingDay) -> ActiveWorkoutState {
            let state = ActiveWorkoutState.running(dayId: day.id, startedAt: SessionCoordinatorLaunchTests.start)
            slots.workoutRaw = state.encoded()
            return state
        }

        func elapsed(at seconds: TimeInterval) -> TimeInterval? {
            slots.workout?.elapsed(at: SessionCoordinatorLaunchTests.after(seconds))
        }
    }

    // MARK: - The route

    @Test("Leaving the screen pauses the day's running stopwatch; coming back lets it run on")
    func sr_47f14f24_ak_fxcj_routePausesAndResumes() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        bench.run(day)

        bench.flow.screenClosed(dayID: day.id, isReadOnly: false, now: Self.after(60))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.slots.workout?.pausedByHand == false)
        #expect(bench.elapsed(at: 600) == 60)

        bench.flow.screenOpened(dayID: day.id, isReadOnly: false, now: Self.after(600))
        #expect(bench.slots.workout?.isRunning == true)
        #expect(bench.elapsed(at: 630) == 90)
    }

    @Test("Another day's screen and a read-only screen never touch the stopwatch")
    func sr_47f14f24_ak_fxcj_routeLeavesForeignStopwatch() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let other = bench.strengthDay()
        let running = bench.run(day)

        bench.flow.screenClosed(dayID: other.id, isReadOnly: false, now: Self.after(60))
        bench.flow.screenClosed(dayID: day.id, isReadOnly: true, now: Self.after(60))
        #expect(bench.slots.workout == running)

        let paused = running.paused(at: Self.after(60))
        bench.slots.workoutRaw = paused.encoded()
        bench.flow.screenOpened(dayID: other.id, isReadOnly: false, now: Self.after(90))
        bench.flow.screenOpened(dayID: day.id, isReadOnly: true, now: Self.after(90))
        #expect(bench.slots.workout == paused)
    }

    @Test("Coming back resumes neither a pause by hand nor one the idle cap opened")
    func sr_47f14f24_ak_fxcj_routeKeepsChosenAndIdlePauses() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        let running = bench.run(day)

        let byHand = running.paused(at: Self.after(60), byHand: true)
        bench.slots.workoutRaw = byHand.encoded()
        bench.flow.screenOpened(dayID: day.id, isReadOnly: false, now: Self.after(90))
        #expect(bench.slots.workout == byHand)

        let idle = running.paused(at: Self.after(60), isIdleCap: true)
        bench.slots.workoutRaw = idle.encoded()
        bench.flow.screenOpened(dayID: day.id, isReadOnly: false, now: Self.after(90))
        #expect(bench.slots.workout == idle)

        // A minimize older than the idle threshold isn't resumed by the return alone either.
        let minimized = running.paused(at: Self.after(60))
        bench.slots.workoutRaw = minimized.encoded()
        let late = 60 + IdleSessionNormalizer.defaultIdleThreshold + 1
        bench.flow.screenOpened(dayID: day.id, isReadOnly: false, now: Self.after(late))
        #expect(bench.slots.workout == minimized)
    }

    // MARK: - The launch

    @Test("The launch stops an orphaned stopwatch at the day's last logged set")
    func sr_eb2f30f4_ak_qgbh_launchHealsToLastSet() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay(loggedAt: Self.after(300))
        bench.run(day)

        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.elapsed(at: 3_600) == 300)
    }

    @Test("Without a logged set the orphaned run counts nothing; a ride stops at its heartbeat")
    func sr_eb2f30f4_ak_rfj8_launchHealsWithoutASet() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let day = bench.strengthDay()
        bench.run(day)
        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.elapsed(at: 3_600) == 0)

        let ride = bench.ride()
        bench.run(ride)
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id, lastSeenRunning: Self.after(240)).encoded()
        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.elapsed(at: 3_600) == 240)
    }

    @Test("The launch leaves a paused stopwatch and the ride that is ridden on again alone")
    func sr_eb2f30f4_ak_j9th_launchLeavesPausedAndPickedUp() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        let running = bench.run(ride)

        bench.flow.healOrphanedStopwatch(pickedUpRide: ride.id, now: Self.after(3_600))
        #expect(bench.slots.workout == running)

        let paused = running.paused(at: Self.after(60))
        bench.slots.workoutRaw = paused.encoded()
        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workout == paused)
    }

    @Test("A stopwatch whose day is gone goes with all the day held; one of a live day stays")
    func sr_8951dff8_ak_jsr5_staleSessionIsReleased() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        let running = bench.run(ride)
        let rideState = ActiveRideState(dayId: ride.id, skips: [120])
        bench.slots.rideRaw = rideState.encoded()
        bench.recordings.files = [ride.id]
        bench.drafts.save(TrainingSessionModel.Draft(touched: [UUID()]), dayID: ride.id, now: Self.start)

        bench.flow.releaseStaleSession(liveDayIDs: [ride.id])
        #expect(bench.slots.workout == running)
        #expect(bench.slots.ride == rideState)
        #expect(bench.recordings.files == [ride.id])
        #expect(bench.drafts.load(dayID: ride.id) != nil)

        bench.flow.releaseStaleSession(liveDayIDs: [UUID()])
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)
        #expect(bench.drafts.load(dayID: ride.id) == nil)

        // No stopwatch at all is never stale: another ride's state stays.
        bench.slots.rideRaw = rideState.encoded()
        bench.flow.releaseStaleSession(liveDayIDs: [])
        #expect(bench.slots.ride == rideState)
    }

    @Test("The launch frees the slot a finished ride still holds; an open ride and a skipped strength day keep it")
    func sr_8951dff8_ak_chhp_finishedRideFreesSlot() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        bench.slots.workoutRaw = bench.run(ride).paused(at: Self.after(60)).encoded()
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id).encoded()
        bench.recordings.files = [ride.id]

        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workout?.dayId == ride.id)
        #expect(bench.slots.ride?.dayId == ride.id)
        #expect(bench.recordings.files == [ride.id])

        ride.status = .completed
        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
        #expect(bench.recordings.files.isEmpty)

        // A set confirmed on a skipped day runs its stopwatch, and the day stays skipped.
        let strength = bench.strengthDay()
        strength.status = .skipped
        bench.slots.workoutRaw = bench.run(strength).paused(at: Self.after(60)).encoded()
        bench.flow.healOrphanedStopwatch(pickedUpRide: nil, now: Self.after(3_600))
        #expect(bench.slots.workout?.dayId == strength.id)
    }

    @Test("The launch picks up only a planned ride whose stopwatch runs beside its ride state")
    func sr_8b27212f_ak_p70g_rideToPickUp() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        let running = bench.run(ride)

        // No ride state: not a ride under way.
        #expect(bench.flow.rideToPickUpAtLaunch() == nil)

        bench.slots.rideRaw = ActiveRideState(dayId: ride.id).encoded()
        #expect(bench.flow.rideToPickUpAtLaunch()?.id == ride.id)

        // Paused: the rider stopped it, or the screen was left.
        bench.slots.workoutRaw = running.paused(at: Self.after(60)).encoded()
        #expect(bench.flow.rideToPickUpAtLaunch() == nil)

        // Another ride's state beside the stopwatch.
        bench.slots.workoutRaw = running.encoded()
        bench.slots.rideRaw = ActiveRideState(dayId: UUID()).encoded()
        #expect(bench.flow.rideToPickUpAtLaunch() == nil)

        // A ride that is done.
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id).encoded()
        ride.status = .completed
        #expect(bench.flow.rideToPickUpAtLaunch() == nil)

        // A strength day's stopwatch.
        let strength = bench.strengthDay()
        bench.run(strength)
        bench.slots.rideRaw = ActiveRideState(dayId: strength.id).encoded()
        #expect(bench.flow.rideToPickUpAtLaunch() == nil)
    }

    // MARK: - The hub's writes

    @Test("The hub writes the stopwatch only over the state it last saw, of the same day")
    func sr_8b27212f_ak_qrxf_storeReplacesOnlyWhatWasSeen() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        let running = bench.run(ride)
        let paused = running.paused(at: Self.after(60), byHand: true)

        #expect(bench.recording.store(paused, replacing: running))
        #expect(bench.slots.workout == paused)

        // The slot changed meanwhile: the hub's view is stale.
        #expect(!bench.recording.store(running.paused(at: Self.after(90)), replacing: running))
        #expect(bench.slots.workout == paused)

        // Never onto another day.
        let other = ActiveWorkoutState.running(dayId: UUID(), startedAt: Self.after(90))
        #expect(!bench.recording.store(other, replacing: paused))
        #expect(bench.slots.workout == paused)

        // Never into an empty slot.
        bench.slots.workoutRaw = ""
        #expect(!bench.recording.store(paused, replacing: paused))
        #expect(bench.slots.workoutRaw.isEmpty)
    }

    @Test("The pick-up stops the ride at its last sign of life and waits for the rider")
    func sr_8b27212f_ak_p70g_pickUpHealsAndWaits() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        bench.run(ride)
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id, lastSeenRunning: Self.after(240)).encoded()

        // Not this ride's stopwatch: nothing happens.
        #expect(bench.recording.pickUpAtLaunch(dayID: UUID(), now: Self.after(900)) == nil)
        #expect(bench.slots.workout?.isRunning == true)

        let picked = try #require(bench.recording.pickUpAtLaunch(dayID: ride.id, now: Self.after(900)))
        #expect(picked.clock == bench.slots.workout)
        #expect(picked.clock.isRunning == false)
        #expect(picked.clock.pausedByHand == false)
        #expect(bench.elapsed(at: 900) == 240)
        #expect(picked.phase == .waiting(until: Self.after(900 + RidePickUp.wait)))

        // A stopwatch that doesn't run is not picked up again.
        #expect(bench.recording.pickUpAtLaunch(dayID: ride.id, now: Self.after(901)) == nil)
    }

    @Test("A picked-up ride runs on once the rider pedals, with a fresh heartbeat")
    func sr_8b27212f_ak_p70g_pickUpResumesOnPedalling() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        bench.run(ride)
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id, lastSeenRunning: Self.after(240)).encoded()
        let picked = try #require(bench.recording.pickUpAtLaunch(dayID: ride.id, now: Self.after(900)))

        let waiting = bench.recording.followPickedUp(
            dayID: ride.id, phase: picked.phase, isPedalling: false, now: Self.after(910)
        )
        #expect(waiting == .wait)
        #expect(bench.slots.workout == picked.clock)

        let step = bench.recording.followPickedUp(
            dayID: ride.id, phase: picked.phase, isPedalling: true, now: Self.after(920)
        )
        let resumed = try #require(bench.slots.workout)
        #expect(step == .resume(resumed))
        #expect(resumed.isRunning)
        #expect(bench.elapsed(at: 950) == 270)
        #expect(bench.slots.ride?.lastSeenRunning == Self.after(920))

        // From then on the pick-up follows the running stopwatch.
        let following = bench.recording.followPickedUp(
            dayID: ride.id, phase: .riding, isPedalling: false, now: Self.after(930)
        )
        #expect(following == .follow(resumed))
        #expect(bench.slots.workout == resumed)
    }

    @Test("The pick-up ends when nobody pedals in time, and once the stopwatch stops or goes")
    func sr_8b27212f_ak_p70g_pickUpEnds() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        bench.run(ride)
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id).encoded()
        let picked = try #require(bench.recording.pickUpAtLaunch(dayID: ride.id, now: Self.after(900)))

        // The wait ran out: pedalling no longer resumes it.
        let late = bench.recording.followPickedUp(
            dayID: ride.id, phase: picked.phase, isPedalling: true, now: Self.after(900 + RidePickUp.wait)
        )
        #expect(late == .end)
        #expect(bench.slots.workout == picked.clock)

        // A ride that was ridden on and is paused again ends the pick-up.
        let paused = bench.recording.followPickedUp(
            dayID: ride.id, phase: .riding, isPedalling: true, now: Self.after(910)
        )
        #expect(paused == .end)
        #expect(bench.slots.workout == picked.clock)

        // The stopwatch went to another day.
        bench.slots.workoutRaw = ActiveWorkoutState.running(dayId: UUID(), startedAt: Self.after(905)).encoded()
        let taken = bench.recording.followPickedUp(
            dayID: ride.id, phase: picked.phase, isPedalling: true, now: Self.after(910)
        )
        #expect(taken == .end)
    }

    @Test("Another ride's screen taking the devices pauses the picked-up ride, and only that one")
    func sr_8b27212f_ak_p70g_pausePickedUp() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        let running = bench.run(ride)

        bench.recording.pausePickedUp(dayID: UUID(), now: Self.after(60))
        #expect(bench.slots.workout == running)

        bench.recording.pausePickedUp(dayID: ride.id, now: Self.after(60))
        #expect(bench.slots.workout?.isRunning == false)
        #expect(bench.slots.workout?.pausedByHand == false)
        #expect(bench.elapsed(at: 600) == 60)
    }

    @Test("The hub's heartbeat moves only the state of its own ride")
    func sr_8b27212f_ak_qrxf_heartbeat() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        bench.run(ride)

        // No ride state: none is made up.
        bench.recording.markSeenRunning(dayID: ride.id, now: Self.after(10))
        #expect(bench.slots.rideRaw.isEmpty)

        let state = ActiveRideState(dayId: ride.id, skips: [120])
        bench.slots.rideRaw = state.encoded()
        bench.recording.markSeenRunning(dayID: UUID(), now: Self.after(10))
        #expect(bench.slots.ride == state)

        bench.recording.markSeenRunning(dayID: ride.id, now: Self.after(10))
        #expect(bench.slots.ride?.lastSeenRunning == Self.after(10))
        #expect(bench.slots.ride?.skips == [120])
    }

    @Test("A ride without devices beats on its save too, only while it runs")
    func sr_8b27212f_ak_ttxj_heartbeatWithoutValues() throws {
        let container = try TestSchema.makeContainer()
        let bench = try Bench(context: container.mainContext)
        defer { bench.close() }
        let ride = bench.ride()
        let running = bench.run(ride)
        bench.slots.rideRaw = ActiveRideState(dayId: ride.id, lastSeenRunning: Self.after(300)).encoded()

        // Another day's stopwatch or a paused one leaves the anchor where it is.
        bench.recording.markSeenRunning(dayID: UUID(), clock: running, now: Self.after(310))
        let paused = running.paused(at: Self.after(305))
        bench.recording.markSeenRunning(dayID: ride.id, clock: paused, now: Self.after(310))
        bench.recording.markSeenRunning(dayID: ride.id, clock: nil, now: Self.after(310))
        #expect(bench.slots.ride?.lastSeenRunning == Self.after(300))

        // The save on the way into the background, with nothing recorded: the anchor moves.
        bench.recording.markSeenRunning(dayID: ride.id, clock: running, now: Self.after(310))
        #expect(bench.slots.ride?.lastSeenRunning == Self.after(310))

        // A kill while locked heals the ride to that save, not to the screen's last beat.
        let picked = try #require(bench.recording.pickUpAtLaunch(dayID: ride.id, now: Self.after(2_700)))
        #expect(picked.clock.isRunning == false)
        #expect(bench.elapsed(at: 2_700) == 310)
    }
}
