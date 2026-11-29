import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #592: the compact series, the duplicate check and the import itself.
@MainActor
@Suite("ActivityImport")
struct ActivityImportTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    private func activity(
        at offset: TimeInterval, seconds: Double = 3_600, externalID: String = "", sport: ActivitySport = .ride
    ) -> ParsedActivity {
        ParsedActivity(
            source: externalID.isEmpty ? .file : .stravaArchive, fileFormat: .fit, sport: sport,
            name: "Ride \(Int(offset))", notes: "", start: start.addingTimeInterval(offset),
            elapsedSeconds: seconds, movingSeconds: seconds - 60, distanceMeters: 30_000, ascentMeters: 250,
            averagePower: 190, maxPower: 600, averageHeartRate: 140, maxHeartRate: 170, averageCadence: 88,
            calories: 800, sourceFileName: "activities/\(Int(offset)).fit.gz", externalID: externalID,
            seriesData: Data([1, 2, 3])
        )
    }

    // MARK: - Series

    @Test("A series survives its binary form, gaps, negative altitudes and laps included")
    func sr_315f414f_ak_my6y_seriesRoundTrip() throws {
        let points = [
            ActivityPoint(time: start, latitude: 48.1351, longitude: 11.582, altitude: -12.3, distance: 0,
                          speed: 8.25, heartRate: 140, cadence: 90, power: 210),
            ActivityPoint(time: start.addingTimeInterval(1.4), latitude: 48.13515, longitude: 11.58205,
                          altitude: -12.1, distance: 8.3, speed: 8.3, heartRate: 141, cadence: 91, power: 215),
            // Smart recording: nothing for two seconds, then a point without position.
            ActivityPoint(time: start.addingTimeInterval(4), distance: 33, power: 0),
            // Before the start, and past a day: dropped.
            ActivityPoint(time: start.addingTimeInterval(-5), power: 999),
            ActivityPoint(time: start.addingTimeInterval(TimeInterval(ActivitySeries.maxSeconds)), power: 999)
        ]
        let series = ActivitySeries(points: points, start: start, lapStarts: [start, start.addingTimeInterval(4)])
        #expect(series.count == 5)
        #expect(series.power == [210, 215, nil, nil, 0])
        #expect(series.altitude[0] == -123)
        #expect(series.latitude[1] == 481_351_500)
        #expect(series.speed[0] == 8_250)
        #expect(series.distance[4] == 330)
        #expect(series.lapStarts == [4])
        let coordinate = try #require(series.coordinate(at: 0))
        #expect(abs(coordinate.latitude - 48.1351) < 1e-7)
        #expect(series.coordinate(at: 2) == nil)
        #expect(series.coordinate(at: 99) == nil)

        let decoded = try #require(ActivitySeries(data: try series.encoded()))
        #expect(decoded == series)
        #expect(ActivitySeries(data: Data([3, 0, 0])) == nil)
        #expect(ActivitySeries(data: Data([1, 9, 9, 9])) == nil)
        #expect(ActivitySeries(data: Data()) == nil)
    }

    @Test("Two hours at one second stay well under 150 KB")
    func sr_315f414f_ak_zsxf_seriesStaysCompact() throws {
        let points = (0..<7_200).map { second in
            let t = Double(second)
            return ActivityPoint(
                time: start.addingTimeInterval(t), latitude: 48 + t * 0.00005 + sin(t / 30) * 0.0002,
                longitude: 11 + t * 0.00007, altitude: 500 + 40 * sin(t / 600), distance: t * 8.4,
                speed: 8 + sin(t / 20), heartRate: 130 + second % 25, cadence: 80 + second % 15,
                power: 150 + (second * 37) % 160
            )
        }
        let data = try ActivitySeries(points: points, start: start).encoded()
        #expect(data.count < 150_000)
        #expect(ActivitySeries(data: data)?.count == 7_200)
    }

    // MARK: - Duplicates

    @Test("Same start within two minutes and a similar length is a duplicate")
    func sr_e4700df9_ak_c1rw_duplicateRule() {
        // The app always knows the sport; overlapping counts only between known sports.
        let known = KnownActivity(start: start, durationSeconds: 3_600, sport: .ride)
        #expect(ActivityImport.isSame(activity(at: 90), as: known))
        // Started later, but over the same hour: the same ride recorded twice (data review N4).
        #expect(ActivityImport.isSame(activity(at: 150), as: known))
        #expect(!ActivityImport.isSame(activity(at: 3_600), as: known))   // right after it
        #expect(ActivityImport.isSame(activity(at: 30, seconds: 3_100), as: known))   // 8 min shorter
        #expect(!ActivityImport.isSame(activity(at: 30, seconds: 1_200), as: known))  // another session
        #expect(ActivityImport.isSame(activity(at: 30, seconds: 1_200), as: KnownActivity(start: start, durationSeconds: nil)))
        #expect(ActivityImport.isSame(
            activity(at: 86_400, externalID: "42"), as: KnownActivity(start: start, durationSeconds: 60, externalID: "42")
        ))
        #expect(ActivityImport.isSimilarDuration(10_000, 8_200))   // 18 %
        #expect(!ActivityImport.isSimilarDuration(10_000, 7_500))
    }

    @Test("A ride recorded side by side counts once; another sport at the same time doesn't match")
    func sr_e4700df9_ak_c1rw_parallelRecording() {
        // The KICKR ride in Capybara, 18:00–19:00; the Edge started five minutes earlier.
        let kickr = KnownActivity(start: start, durationSeconds: 3_600, sport: .indoorRide)
        #expect(ActivityImport.isSame(activity(at: -300, seconds: 3_900), as: kickr))
        // Barely touching it: a separate session.
        #expect(!ActivityImport.isSame(activity(at: 3_000, seconds: 3_600), as: kickr))
        // Same start, other sport: not the ride.
        #expect(!ActivityImport.isSame(activity(at: 0, sport: .run), as: kickr))
        #expect(ActivityImport.isSame(activity(at: 0, sport: .other), as: kickr))
        // Without a duration on the known side only the start decides, as before.
        let unknownLength = KnownActivity(start: start, durationSeconds: nil, sport: .ride)
        #expect(ActivityImport.isSame(activity(at: 60), as: unknownLength))
        #expect(!ActivityImport.isSame(activity(at: 600), as: unknownLength))

        // An untyped workout overlapping the ride stays its own activity.
        #expect(!ActivityImport.isSame(activity(at: 1_500, seconds: 3_600, sport: .other), as: kickr))

        let preview = ActivityImport.preview([activity(at: -300, seconds: 3_900)], known: [kickr])
        #expect(preview.toImport.isEmpty)
        #expect(preview.duplicateCount == 1)

        // The parallel recording never refreshes the imported ride: its series runs on another clock.
        var edge = activity(at: -300, seconds: 3_900)
        edge.hasBalance = true
        let imported = KnownActivity(start: start, durationSeconds: 3_600, activityID: UUID(), sport: .ride)
        let parallel = ActivityImport.preview([edge], known: [imported])
        #expect(parallel.duplicateCount == 1)
        #expect(parallel.toRefresh.isEmpty)
        // The same file again (same start) still does.
        var copy = activity(at: 0)
        copy.hasBalance = true
        #expect(ActivityImport.preview([copy], known: [imported]).toRefresh.count == 1)
    }

    @Test("The preview skips known activities and repeats within the files, oldest first")
    func sr_e4700df9_ak_xsp1_previewCountsAndOrders() {
        let parsed = [
            activity(at: 86_400 * 3, sport: .run),
            activity(at: 0),                              // known (trained in Capybara)
            activity(at: 86_400, externalID: "7"),
            activity(at: 86_400 * 2, externalID: "8"),
            activity(at: 86_400 + 30, externalID: ""),    // the same ride again as a single file
            activity(at: 86_400 * 5, externalID: "9")     // imported before (by Strava id)
        ]
        let known = [
            KnownActivity(start: start.addingTimeInterval(45), durationSeconds: 3_500),
            KnownActivity(start: start.addingTimeInterval(86_400 * 4), durationSeconds: 100, externalID: "9")
        ]
        let failure = ActivityImportFailure(fileName: "b.fit", reason: "damaged")
        let preview = ActivityImport.preview(
            parsed, failures: [failure, ActivityImportFailure(fileName: "a.gpx", reason: "x")],
            withoutFileCount: 2, known: known
        )
        #expect(preview.toImport.map(\.externalID) == ["7", "8", ""])
        #expect(preview.toImport.map(\.sport) == [.ride, .ride, .run])
        #expect(preview.duplicateCount == 3)
        #expect(preview.withoutFileCount == 2)
        #expect(preview.failures.map(\.fileName) == ["a.gpx", "b.fit"])
        #expect(preview.firstStart == start.addingTimeInterval(86_400))
        #expect(preview.lastStart == start.addingTimeInterval(86_400 * 3))
        #expect(preview.countsBySport.map(\.sport) == [.ride, .run])
        #expect(preview.countsBySport.map(\.count) == [2, 1])
    }

    @Test("Known activities: imports and the athlete's own finished sessions, not a coached athlete's")
    func sr_e4700df9_ak_xsp1_knownActivitiesFromStore() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let own = AthleteProfile()
        context.insert(own)
        let coached = AthleteProfile()
        coached.isCoachedAthlete = true
        context.insert(coached)

        func day(for profile: AthleteProfile, status: TrainingDayStatus) -> TrainingDay {
            let block = TrainingBlock()
            context.insert(block)
            block.profile = profile
            let cycle = TrainingCycle()
            context.insert(cycle)
            cycle.block = block
            let day = TrainingDay()
            context.insert(day)
            day.cycle = cycle
            day.status = status
            return day
        }
        let ride = day(for: own, status: .completed)
        ride.sessionType = .cycling
        ride.rideResult = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(3_700), durationSeconds: 3_600
        )
        let strength = day(for: own, status: .completed)
        strength.startedAt = start.addingTimeInterval(86_400)
        strength.durationSeconds = 4_200
        _ = day(for: own, status: .planned)
        let theirs = day(for: coached, status: .completed)
        theirs.startedAt = start.addingTimeInterval(86_400 * 2)
        theirs.durationSeconds = 3_000
        try ActivityImport.insert([activity(at: 86_400 * 3, externalID: "5")], into: context)

        let known = try ActivityImport.knownActivities(in: context).sorted { $0.start < $1.start }
        #expect(known.map(\.start) == [start, start.addingTimeInterval(86_400), start.addingTimeInterval(86_400 * 3)])
        #expect(known[0].durationSeconds == 3_700)
        #expect(known[1].durationSeconds == 4_200)
        #expect(known[2].externalID == "5")
    }

    @Test("The import stores every figure and the series, and reads them back")
    func sr_315f414f_ak_my6y_insertStoresEverything() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        var parsed = activity(at: 0, externalID: "11")
        let series = ActivitySeries(points: [ActivityPoint(time: start, power: 100)], start: start)
        parsed.seriesData = try series.encoded()
        let importedAt = start.addingTimeInterval(1_000_000)
        try ActivityImport.insert([parsed, activity(at: 86_400, sport: .hike)], into: context, importedAt: importedAt)

        let stored = try context.fetch(FetchDescriptor<ExternalActivity>()).sorted { $0.startDate < $1.startDate }
        #expect(stored.count == 2)
        let first = try #require(stored.first)
        #expect(first.source == .stravaArchive)
        #expect(first.fileFormat == .fit)
        #expect(first.sport == .ride)
        #expect(first.name == "Ride 0")
        #expect(first.startDate == start)
        #expect(first.endDate == start.addingTimeInterval(3_600))
        #expect(first.movingSeconds == 3_540)
        #expect(first.distanceMeters == 30_000)
        #expect(first.averagePower == 190)
        #expect(first.maxHeartRate == 170)
        #expect(first.externalID == "11")
        #expect(first.importedAt == importedAt)
        #expect(first.series == series)
        #expect(first.hasSeries)
        #expect(stored[1].sport == .hike)
        #expect(!stored[1].sport.isCycling)
    }
}
