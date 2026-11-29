import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #627: imported rides on the trainer join the history of their workout.
@MainActor
@Suite("RideWorkoutHistory")
struct RideWorkoutHistoryTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    // MARK: - Same workout

    @Test("Names match ignoring case, accents and punctuation")
    func sr_f622d742_ak_mysd_normalizedNames() {
        #expect(RideHistory.normalizedWorkoutName("Zone 2 - 1H") == "zone 2 1h")
        #expect(RideHistory.normalizedWorkoutName("  Zone 2 1H ") == "zone 2 1h")
        #expect(RideHistory.normalizedWorkoutName("Wahoo SYSTM: MAP Progression 1: 2 Sets 8 x 30/15")
            == "wahoo systm map progression 1 2 sets 8 x 30 15")
        #expect(RideHistory.normalizedWorkoutName("Schwelle Übung") == "schwelle ubung")
        #expect(RideHistory.normalizedWorkoutName(" - ").isEmpty)
    }

    @Test("Same name and at most 20 % apart make the same workout")
    func sr_f622d742_ak_mysd_sameWorkout() {
        #expect(RideHistory.isSameWorkout(name: "Zone 2 1H", seconds: 3_600, as: "zone 2 - 1h", seconds: 3_908))
        #expect(RideHistory.isSameWorkout(
            name: "Sub-Threshold: 2x20", seconds: 5_400, as: "Sub-Threshold: 2x20", seconds: 4_800
        ))
        // "Radfahren - Indoor" once one hour, once two: not the same.
        #expect(!RideHistory.isSameWorkout(
            name: "Radfahren - Indoor", seconds: 3_600, as: "Radfahren - Indoor", seconds: 7_200
        ))
        #expect(!RideHistory.isSameWorkout(name: "The Cure", seconds: 1_780, as: "Revolver", seconds: 1_780))
        #expect(!RideHistory.isSameWorkout(name: "", seconds: 1_780, as: "", seconds: 1_780))
        #expect(!RideHistory.isSameWorkout(name: "The Cure", seconds: 0, as: "The Cure", seconds: 1_780))
    }

    @Test("A workout key carries the normalized name and duration back")
    func sr_f622d742_ak_mysd_workoutKey() throws {
        let key = try #require(RideHistory.workoutKey(name: "MAP Progression | 30/15", seconds: 1_799.6))
        let parsed = try #require(RideHistory.workout(ofKey: key))
        #expect(parsed.name == "map progression 30 15")
        #expect(parsed.seconds == 1_800)
        #expect(RideHistory.workoutKey(name: "  ", seconds: 1_800) == nil)
        #expect(RideHistory.workout(ofKey: "template:vo2max") == nil)
    }

    @Test("A note shows its first non-empty line, cut with an ellipsis")
    func sr_f622d742_ak_tqr4_noteLine() {
        #expect(RideHistory.noteLine("\n  @95%  \nfelt good") == "@95%")
        #expect(RideHistory.noteLine(" \n ") == nil)
        let long = String(repeating: "a", count: 40)
        #expect(RideHistory.noteLine(long)?.count == RideHistory.noteLineLength)
        #expect(RideHistory.noteLine(long)?.hasSuffix("…") == true)
    }

    // MARK: - Rides of a unit

    private func series(seconds: Int, power: Int, positions: Bool = false) throws -> Data {
        let points = (0..<seconds).map { second in
            ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)),
                latitude: positions ? 48 + Double(second) * 10 / 111_195 : nil,
                longitude: positions ? 11 : nil,
                speed: 10, heartRate: 140, cadence: 90, power: power
            )
        }
        return try ActivitySeries(points: points, start: start).encoded()
    }

    private func activity(
        _ name: String, sport: ActivitySport = .indoorRide, seconds: Double, daysLater: Double,
        in context: ModelContext
    ) -> ExternalActivity {
        let activity = ExternalActivity()
        activity.name = name
        activity.sport = sport
        activity.elapsedSeconds = seconds
        activity.movingSeconds = seconds
        activity.startDate = start.addingTimeInterval(daysLater * 86_400)
        context.insert(activity)
        return activity
    }

    @Test("An imported workout's unit gathers the same workout, imported and trained, oldest first")
    func sr_f622d742_ak_mysd_ridesOfWorkout() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let current = activity("Wahoo SYSTM: The Cure", seconds: 1_780, daysLater: 10, in: context)
        let earlier = activity("wahoo systm - the cure", seconds: 1_790, daysLater: 2, in: context)
        _ = activity("Wahoo SYSTM: The Cure", seconds: 3_600, daysLater: 3, in: context)
        _ = activity("Wahoo SYSTM: Revolver", seconds: 1_780, daysLater: 4, in: context)
        _ = activity("Wahoo SYSTM: The Cure", sport: .run, seconds: 1_780, daysLater: 5, in: context)
        let outdoor = activity("Wahoo SYSTM: The Cure", sport: .ride, seconds: 1_780, daysLater: 6, in: context)
        outdoor.seriesData = try series(seconds: 60, power: 200, positions: true)
        let day = TrainingDay()
        context.insert(day)
        day.sessionType = .cycling
        day.status = .completed
        day.rideName = "The Cure"
        day.rideResult = RideResult(
            source: .trainer, startedAt: start.addingTimeInterval(86_400), finishedAt: start.addingTimeInterval(88_180),
            durationSeconds: 1_780
        )
        let named = TrainingDay()
        context.insert(named)
        named.sessionType = .cycling
        named.status = .completed
        named.rideName = "Wahoo SYSTM: The Cure"
        named.rideResult = RideResult(
            source: .trainer, startedAt: start.addingTimeInterval(7 * 86_400),
            finishedAt: start.addingTimeInterval(7 * 86_400 + 1_800), durationSeconds: 1_800
        )

        let key = try #require(RideHistory.key(of: current))
        #expect(RideHistory.key(of: outdoor) == nil)
        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let rides = RideHistory.rides(ofKey: key, days: days, activities: activities)
        #expect(rides.activities.map(\.id) == [earlier.id, current.id])
        #expect(rides.days.map(\.id) == [named.id])
    }

    @Test("An imported ride without a route outdoors is a workout too, one with a route is not")
    func sr_f622d742_ak_mysd_outdoorWithoutRoute() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let noGPS = activity("Rolle", sport: .ride, seconds: 1_800, daysLater: 1, in: context)
        noGPS.seriesData = try series(seconds: 60, power: 200)
        let routed = activity("Rolle", sport: .ride, seconds: 1_800, daysLater: 2, in: context)
        routed.seriesData = try series(seconds: 60, power: 200, positions: true)
        #expect(RideHistory.key(of: noGPS) != nil)
        #expect(RideHistory.key(of: routed) == nil)
    }

    @Test("Imported rides become history points measured over the whole ride")
    func sr_f622d742_ak_tqr4_pointsOfImportedRides() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = activity("The Cure", seconds: 600, daysLater: 1, in: context)
        ride.notes = "@95%"
        ride.averagePower = 180
        ride.averageHeartRate = 140
        ride.seriesData = try series(seconds: 600, power: 180)
        let noSeries = activity("The Cure", seconds: 600, daysLater: 2, in: context)

        let points = RideTrend.points([ride, noSeries], profile: nil)
        #expect(points.count == 1)
        let point = try #require(points.first)
        #expect(point.dayID == ride.id)
        #expect(point.note == "@95%")
        #expect(point.summary.workPower == 180)
        #expect(point.summary.workHeartRate == 140)
        #expect(point.summary.workCadence == 90)
        #expect(abs((point.summary.efficiency ?? 0) - 180.0 / 140.0) < 0.01)
        #expect(point.summary.intervals.isEmpty)
    }

    @Test("An imported series becomes a recording second by second, speed in 0.01 km/h, short gaps filled")
    func sr_f622d742_ak_tqr4_samplesFromSeries() {
        let points = [0, 1, 3].map { second in
            ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), speed: 10, heartRate: 140, cadence: 90,
                power: 200 + second, balanceLeft: 49.5
            )
        }
        let samples = RideSamples(activitySeries: ActivitySeries(points: points, start: start))
        #expect(samples.count == 4)
        // A short gap (smart recording) carries the earlier value, as on the activity page.
        #expect(samples.power == [200, 201, 201, 203])
        #expect(samples.heartRate[2] == 140)
        #expect(samples.cadence[2] == nil)
        #expect(samples.cadence[3] == 90)
        #expect(samples.speed[0] == 3_600)
        #expect(samples.balance[0] == 495)
        #expect(samples.erg.allSatisfy { $0 == nil })
    }
}
