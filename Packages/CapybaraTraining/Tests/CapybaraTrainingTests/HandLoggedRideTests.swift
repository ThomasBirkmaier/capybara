import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #1116 (review F5): a planned ride ridden outside, ticked off with "Log ride" and imported
/// from the bike computer too, is one ride in either order, and a log typed in a day later lies
/// on the ride's own day.
@Suite("Rides logged by hand and their imports")
@MainActor
struct HandLoggedRideTests {

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// Sunday's plan day at midnight, local time.
    private static let sunday = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))

    private static func at(_ hours: Double, daysLater: Int = 0) -> Date {
        sunday.addingTimeInterval(Double(daysLater) * 86_400 + hours * 3_600)
    }

    private struct Bench {
        let container: ModelContainer
        let slots = WalkSlots()
        let recordings = SessionCoordinatorRideTests.SampleRecordings()
        var context: ModelContext { container.mainContext }
        let block = TrainingBlock()
        let profile = AthleteProfile()

        init() throws {
            container = try TestSchema.makeContainer()
            profile.powerProfile = PowerProfile(thresholdWatts: 260, maxHeartRate: 190)
            container.mainContext.insert(profile)
            block.profile = profile
            container.mainContext.insert(block)
        }

        var flow: SessionCoordinator {
            SessionCoordinator(slots: slots, recordings: recordings, context: context)
        }

        /// A planned two-hour ride on Sunday, in the block.
        func plannedRide(startMinute: Int? = nil) -> TrainingDay {
            let cycle = TrainingCycle()
            cycle.block = block
            cycle.isRoot = true
            context.insert(cycle)
            let day = TrainingDay()
            day.date = HandLoggedRideTests.sunday
            day.cycle = cycle
            day.sessionType = .cycling
            day.plannedStartMinute = startMinute
            day.rideSegments = [
                RideSegment(
                    name: "Endurance", seconds: 7_200, mode: .erg,
                    power: TargetCorridor.Range(180, 180), ergWatts: 180
                )
            ]
            context.insert(day)
            context.saveChanges()
            return day
        }

        /// The outside ride as the bike computer recorded it.
        func imported(start: Date, seconds: Double) -> ExternalActivity {
            let activity = ExternalActivity()
            activity.sport = .ride
            activity.startDate = start
            activity.elapsedSeconds = seconds
            activity.movingSeconds = seconds
            activity.averagePower = 180
            context.insert(activity)
            context.saveChanges()
            return activity
        }

        func log(_ day: TrainingDay, seconds: Double, now: Date) {
            #expect(flow.finishRide(
                day, isLive: false, entry: RideDayActions.Entry(durationSeconds: seconds, avgPower: 180),
                profile: nil, now: now
            ))
        }
    }

    private static func parsed(start: Date, seconds: Double) -> ParsedActivity {
        ParsedActivity(
            source: .file, fileFormat: .fit, sport: .ride, name: "Ride", notes: "", start: start,
            elapsedSeconds: seconds, movingSeconds: seconds - 60, distanceMeters: 60_000, ascentMeters: 400,
            averagePower: 180, maxPower: 500, averageHeartRate: 135, maxHeartRate: 160, averageCadence: 88,
            calories: 1_500, sourceFileName: "Garmin Edge #\(Int(start.timeIntervalSince1970)).fit", externalID: "",
            seriesData: Data([1, 2, 3])
        )
    }

    @Test("A ride logged on Monday lies on Sunday, at its planned start or at noon")
    func sr_e4700df9_ak_cd4b_logLiesOnItsDay() throws {
        let bench = try Bench()
        let monday = Self.at(8, daysLater: 1)
        let planned = bench.plannedRide(startMinute: 9 * 60 + 30)
        bench.log(planned, seconds: 7_200, now: monday)
        let result = try #require(planned.rideResult)
        #expect(result.startedAt == Self.at(9.5))
        #expect(result.finishedAt == Self.at(11.5))
        #expect(planned.isHandLoggedRide)

        let noon = bench.plannedRide()
        bench.log(noon, seconds: 3_600, now: monday)
        #expect(noon.rideResult?.startedAt == Self.at(12))
        // Logged on its own day, it ends now, as before.
        let today = bench.plannedRide()
        bench.log(today, seconds: 3_600, now: Self.at(20))
        #expect(today.rideResult?.finishedAt == Self.at(20))
        // A ride ridden later the same day than the end it would get still ends before now.
        #expect(RideDayActions.loggedEnd(of: noon, duration: 3_600, now: Self.at(12.5)) == Self.at(12.5))
    }

    @Test("Logged first, then imported: the import is the logged ride; a second ride that day is new")
    func sr_e4700df9_ak_cd4b_logFirst() throws {
        let bench = try Bench()
        let day = bench.plannedRide()
        bench.log(day, seconds: 7_200, now: Self.at(8, daysLater: 1))
        let known = try ActivityImport.knownActivities(in: bench.context)
        #expect(known.contains { $0.isHandLoggedRide })

        // The Edge's ride that morning, 2 h 10 min, and a short spin in the evening.
        let ride = Self.parsed(start: Self.at(7), seconds: 7_800)
        let spin = Self.parsed(start: Self.at(18), seconds: 1_800)
        let preview = ActivityImport.preview([ride, spin], known: known)
        #expect(preview.toImport.map(\.start) == [spin.start])
        #expect(preview.duplicateCount == 1)
        // The log is one ride: a second ride of the same length that day is new.
        let twice = ActivityImport.preview([ride, Self.parsed(start: Self.at(15), seconds: 7_500)], known: known)
        #expect(twice.toImport.map(\.start) == [Self.at(15)])
        // Another sport, or another day, is never the logged ride.
        var run = ride
        run.sport = .run
        #expect(ActivityImport.preview([run], known: known).toImport.count == 1)
        #expect(ActivityImport.preview([Self.parsed(start: Self.at(7, daysLater: 1), seconds: 7_200)], known: known)
            .toImport.count == 1)
    }

    @Test("Imported first, then logged: the log lies at the import's start and the load counts the ride once")
    func sr_e4700df9_ak_cd4b_importFirst() throws {
        let bench = try Bench()
        let day = bench.plannedRide(startMinute: 17 * 60)
        let imported = bench.imported(start: Self.at(7), seconds: 7_500)
        let other = bench.imported(start: Self.at(7, daysLater: 2), seconds: 7_200)
        bench.log(day, seconds: 7_200, now: Self.at(8, daysLater: 1))
        let result = try #require(day.rideResult)
        #expect(result.startedAt == Self.at(7))
        #expect(result.finishedAt == Self.at(9))

        let sessions = TrainingLoad.sessions(
            profile: bench.profile, blocks: [bench.block], rides: [imported, other], exercises: []
        )
        #expect(Set(sessions.map(\.id)) == [imported.id, other.id])
        // Without the import the log counts.
        let alone = TrainingLoad.sessions(profile: bench.profile, blocks: [bench.block], rides: [other], exercises: [])
        #expect(Set(alone.map(\.id)) == [day.id, other.id])
        // Each import covers one log.
        let logs = [
            HandLoggedRide.Log(id: UUID(), start: Self.at(10), seconds: 7_200),
            HandLoggedRide.Log(id: UUID(), start: Self.at(12), seconds: 7_200)
        ]
        let imports = [HandLoggedRide.Import(id: UUID(), start: Self.at(7), seconds: 7_500, sport: .ride)]
        #expect(HandLoggedRide.coveredLogs(logs, imports: imports, calendar: Self.calendar).count == 1)
    }
}
