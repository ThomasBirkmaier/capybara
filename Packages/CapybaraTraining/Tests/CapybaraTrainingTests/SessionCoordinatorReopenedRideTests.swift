import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1112: a ride saved, reopened and ridden again keeps its saved ride until the new one is
/// saved or has ridden as long; "Log ride" waits until a ride is no longer under way; a ride ends
/// where its stopwatch stopped, not when it is saved.
@Suite("SessionCoordinator: reopened rides and the ride's end")
@MainActor
struct SessionCoordinatorReopenedRideTests {

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private struct Bench {
        let slots = WalkSlots()
        let recordings = SessionCoordinatorRideTests.SampleRecordings()
        let context: ModelContext

        var flow: SessionCoordinator {
            SessionCoordinator(slots: slots, recordings: recordings, context: context)
        }

        func ride(_ seconds: [Int]) -> TrainingDay {
            let day = TrainingDay()
            day.sessionType = .cycling
            day.rideSegments = seconds.enumerated().map {
                RideSegment(
                    name: "Segment \($0.offset + 1)", seconds: $0.element, mode: .erg,
                    power: TargetCorridor.Range(200, 200), ergWatts: 200
                )
            }
            context.insert(day)
            context.saveChanges()
            return day
        }

        /// Rides `day` live from `from` for `seconds` at 180 W, with a form change of −5 % at
        /// second 60, and saves it.
        func rideAndSave(_ day: TrainingDay, from: Date, seconds: Int) {
            #expect(flow.startRide(day, freeRide: nil, profile: nil, now: from))
            RideDayActions.changeForm(by: -5, from: 0, at: 60, on: day, context: context)
            recordings.samples[day.id] = SessionCoordinatorRideTests.recorded(seconds: seconds, watts: 180)
            let end = from.addingTimeInterval(TimeInterval(seconds))
            #expect(flow.pauseRideForEnd(dayID: day.id, now: end))
            #expect(flow.finishRide(
                day, isLive: true, entry: RideDayActions.Entry(durationSeconds: TimeInterval(seconds)),
                profile: nil, now: end
            ))
        }
    }

    @Test("A reopened ride ridden again for 90 s and taken over keeps the 30 min it was saved with")
    func sr_4a61786b_ak_jv80_shortReRideKeepsTheSavedRide() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let ride = bench.ride([1_800])
        let other = bench.ride([600])
        bench.rideAndSave(ride, from: Self.start, seconds: 1_800)
        let saved = try #require(ride.rideResult)
        let changes = ride.rideFormChanges
        #expect(changes.count == 1)

        RideDayActions.reopen(ride, context: bench.context)
        #expect(RideDayActions.ridesAgain(ride))
        let again = Self.after(7_200)
        #expect(bench.flow.startRide(ride, freeRide: nil, profile: nil, now: again))
        #expect(!RideDayActions.ridesAgain(ride))
        // The new start rides with fresh form changes and a fresh recording.
        #expect(ride.rideFormChanges.isEmpty)
        bench.recordings.samples[ride.id] = SessionCoordinatorRideTests.recorded(seconds: 90, watts: 120)

        // 90 s later another ride takes over: the prompt says the saved ride stays.
        let takeOver = again.addingTimeInterval(90)
        #expect(RideDayActions.takeOverKeepsEarlierRide(of: ride, stopwatch: bench.slots.workout, now: takeOver))
        #expect(bench.flow.takeOverAndStartRide(other, freeRide: nil, profile: nil, now: takeOver) == .savedRide)

        #expect(ride.status == .completed)
        #expect(ride.rideResult == saved)
        #expect(ride.durationSeconds == 1_800)
        #expect(ride.startedAt == Self.start)
        #expect(ride.rideSamples?.count == 1_800)
        #expect(ride.rideFormChanges == changes)
        #expect(bench.recordings.samples[ride.id] == nil)
        #expect(bench.slots.workout?.dayId == other.id)
    }

    @Test("A reopened ride ridden again for longer than its saved ride is saved with the new ride")
    func sr_4a61786b_ak_jv80_longerReRideReplacesTheSavedRide() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let ride = bench.ride([1_800])
        let other = bench.ride([600])
        bench.rideAndSave(ride, from: Self.start, seconds: 600)

        RideDayActions.reopen(ride, context: bench.context)
        let again = Self.after(7_200)
        #expect(bench.flow.startRide(ride, freeRide: nil, profile: nil, now: again))
        bench.recordings.samples[ride.id] = SessionCoordinatorRideTests.recorded(seconds: 900, watts: 190)
        let takeOver = again.addingTimeInterval(900)
        #expect(!RideDayActions.takeOverKeepsEarlierRide(of: ride, stopwatch: bench.slots.workout, now: takeOver))
        #expect(bench.flow.takeOverAndStartRide(other, freeRide: nil, profile: nil, now: takeOver) == .savedRide)

        #expect(ride.status == .completed)
        #expect(ride.durationSeconds == 900)
        #expect(ride.rideResult?.startedAt == again)
        #expect(ride.rideSamples?.count == 900)
    }

    @Test("A reopened ride started again and discarded is planned with its saved ride as it was")
    func sr_4a61786b_ak_sn3x_discardedReRideGivesTheSavedRideBack() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let ride = bench.ride([1_200])
        bench.rideAndSave(ride, from: Self.start, seconds: 1_200)
        RideDayActions.reopen(ride, context: bench.context)
        let saved = ride.rideResult
        let changes = ride.rideFormChanges
        let segments = ride.rideSegments
        let scaling = ride.rideScaling

        #expect(bench.flow.startRide(ride, freeRide: nil, profile: nil, now: Self.after(5_000)))
        RideDayActions.changeForm(by: 5, from: 0, at: 30, on: ride, context: bench.context)
        bench.flow.discardRide(ride)

        #expect(ride.status == .planned)
        #expect(ride.startedAt == nil)
        #expect(ride.rideResult == saved)
        #expect(ride.rideFormChanges == changes)
        #expect(ride.rideSegments == segments)
        #expect(ride.rideScaling == scaling)
        #expect(bench.slots.workoutRaw.isEmpty)
        #expect(bench.slots.rideRaw.isEmpty)
    }

    @Test("Log ride isn't offered while the ride holds the stopwatch, and is again once it lets go")
    func sr_4a61786b_ak_f4fv_logRideWaitsUntilTheRideLetsGo() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let ride = bench.ride([600])
        let other = bench.ride([600])
        #expect(bench.flow.offersLogRide(ride))

        #expect(bench.flow.startRide(ride, freeRide: nil, profile: nil, now: Self.start))
        #expect(!bench.flow.offersLogRide(ride))
        // Paused and left, it still holds the stopwatch.
        bench.flow.toggleRidePause(dayID: ride.id, now: Self.after(300))
        #expect(!bench.flow.offersLogRide(ride))
        // Another ride is not held back.
        #expect(bench.flow.offersLogRide(other))

        bench.flow.discardRide(ride)
        #expect(bench.flow.offersLogRide(ride))
        // A ridden ride is reopened before it is logged again.
        bench.rideAndSave(ride, from: Self.after(1_000), seconds: 600)
        #expect(!bench.flow.offersLogRide(ride))
    }

    @Test("A ride saved 45 min after it was ended ends where its stopwatch stopped")
    func sr_d6426004_ak_qgc9_rideEndsWhereItsStopwatchStopped() throws {
        let container = try TestSchema.makeContainer()
        let bench = Bench(context: container.mainContext)
        let ride = bench.ride([3_600])
        #expect(bench.flow.startRide(ride, freeRide: nil, profile: nil, now: Self.start))
        bench.recordings.samples[ride.id] = SessionCoordinatorRideTests.recorded(seconds: 3_600, watts: 200)
        #expect(bench.flow.pauseRideForEnd(dayID: ride.id, now: Self.after(3_600)))

        #expect(bench.flow.finishRide(
            ride, isLive: true, entry: RideDayActions.Entry(durationSeconds: 3_600), profile: nil,
            now: Self.after(3_600 + 2_700)
        ))
        let result = try #require(ride.rideResult)
        #expect(result.startedAt == Self.start)
        #expect(result.finishedAt == Self.after(3_600))
        #expect(result.durationSeconds == 3_600)
        #expect(result.pauses == nil)
    }
}
