import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #593: the activity page's figures, curves and map line, and how a ride compares with
/// the others.
@MainActor
@Suite("ActivityAnalysis")
struct ActivityAnalysisTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    /// One point per second for `seconds`: `power(second)` W, 140 bpm, 90 rpm, 10 m/s, riding
    /// north from 48° N 11° E, climbing 1 m every 10 s.
    private func series(
        seconds: Int, power: (Int) -> Int? = { _ in 200 }, positions: Bool = true
    ) -> ActivitySeries {
        let points = (0..<seconds).map { second in
            ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)),
                latitude: positions ? 48 + Double(second) * 10 / 111_195 : nil,
                longitude: positions ? 11 : nil,
                altitude: 500 + Double(second / 10), distance: Double(second) * 10, speed: 10,
                heartRate: 140, cadence: 90, power: power(second)
            )
        }
        return ActivitySeries(points: points, start: start)
    }

    // MARK: - Figures

    @Test("Short gaps carry the earlier value; long gaps and the ends stay empty")
    func sr_94bfc6e0_ak_whs8_filledGaps() {
        let series: [Int?] = [nil, 100, nil, nil, 200] + Array(repeating: nil, count: 11) + [300, nil]
        let filled = ActivityAnalysis.filled(series)
        #expect(filled[0] == nil)
        #expect(filled[2] == 100)
        #expect(filled[3] == 100)
        #expect(filled[4] == 200)
        // 11 empty seconds are a pause.
        #expect(filled[5...15].allSatisfy { $0 == nil })
        #expect(filled[16] == 300)
        #expect(filled[17] == nil)
    }

    @Test("An imported ride's analysis keeps the file's maximum heart rate and power")
    func sr_94bfc6e0_ak_zb48_rideAnalysisKeepsMaxima() {
        let figures = ActivityAnalysis.Figures(
            elapsedSeconds: 600, movingSeconds: 600,
            averagePower: 190, maxPower: 650, averageHeartRate: 135, maxHeartRate: 171
        )
        let summary = RideAnalysis.summarize(
            activity: figures, series: series(seconds: 600), startDate: start, profile: nil
        )
        #expect(summary.maxHeartRate == 171)
        #expect(summary.maxPower == 650)
    }

    @Test("The file's summary wins; the series fills in what it didn't say")
    func sr_94bfc6e0_ak_zb48_summaryPrefersFile() {
        let figures = ActivityAnalysis.Figures(
            elapsedSeconds: 3_700, movingSeconds: 3_600, distanceMeters: 36_000, ascentMeters: 420,
            averagePower: 190, maxPower: 650, averageHeartRate: 135, maxHeartRate: 171, averageCadence: 85
        )
        let summary = ActivityAnalysis.summarize(figures: figures, series: series(seconds: 3_600), profile: nil)
        #expect(summary.movingSeconds == 3_600)
        #expect(summary.distanceMeters == 36_000)
        #expect(summary.ascentMeters == 420)
        #expect(summary.averageSpeed == 10)
        #expect(summary.averagePower == 190)
        #expect(summary.maxPower == 650)
        #expect(summary.averageHeartRate == 135)
        #expect(summary.averageCadence == 85)
        // Measured from the series either way.
        #expect(summary.kilojoules == 720)
        #expect(summary.normalizedPower.map { abs($0 - 200) < 0.001 } == true)
        #expect(summary.bests.twentyMinutes == 200)
        // No profile, no zones and no intensity.
        #expect(summary.powerZoneSeconds.isEmpty)
        #expect(summary.intensityFactor == nil)
    }

    @Test("Without a summary in the file the series gives the figures, zones from the profile")
    func sr_94bfc6e0_ak_zb48_summaryFromSeries() {
        let profile = PowerProfile(thresholdWatts: 250, maxHeartRate: 190)
        let summary = ActivityAnalysis.summarize(
            figures: ActivityAnalysis.Figures(elapsedSeconds: 600), series: series(seconds: 600), profile: profile
        )
        #expect(summary.movingSeconds == 600)
        // The last point lies at 5 990 m.
        #expect(summary.distanceMeters == 5_990)
        // 500 m to 559 m, a climb counted from 3 m on.
        #expect(summary.ascentMeters.map { $0 >= 57 && $0 <= 59 } == true)
        #expect(summary.averagePower == 200)
        #expect(summary.maxPower == 200)
        #expect(summary.averageHeartRate == 140)
        #expect(summary.averageCadence == 90)
        #expect(summary.intensityFactor.map { abs($0 - 0.8) < 0.001 } == true)
        // 200 W of 250 W FTP is Z3 (75–90 %), 140 of 190 bpm Z3 (70–80 %).
        #expect(summary.powerZoneSeconds.count == 6)
        #expect(summary.powerZoneSeconds[2] == 600)
        #expect(summary.heartRateZoneSeconds[2] == 600)
    }

    @Test("A file without samples keeps only its summary")
    func sr_94bfc6e0_ak_zb48_summaryWithoutSeries() {
        let summary = ActivityAnalysis.summarize(
            figures: ActivityAnalysis.Figures(elapsedSeconds: 1_800, averagePower: 150), series: nil, profile: nil
        )
        #expect(summary.averagePower == 150)
        #expect(summary.kilojoules == nil)
        #expect(summary.bests.isEmpty)
        #expect(summary.movingSeconds == nil)
    }

    @Test("Climbing ignores the altimeter's noise")
    func sr_94bfc6e0_ak_whs8_ascentIgnoresNoise() {
        // ±1 m noise around 500 m, then a 20-m climb.
        let noisy: [Int?] = [5_000, 5_010, 4_990, 5_010, 4_990, nil, 5_000] + (0...20).map { 5_000 + $0 * 10 }
        let ascent = ActivityAnalysis.ascent(noisy)
        #expect(ascent.map { $0 >= 19 && $0 <= 21 } == true)
    }

    // MARK: - Curves and map

    @Test("The curves have at most the point budget, pauses left out")
    func sr_94bfc6e0_ak_whs8_traceBuckets() {
        // 1 200 s with a 5-min pause (no data) in the middle.
        let ridden = series(seconds: 1_200, power: { _ in 250 })
        var points = (0..<1_200).compactMap { second -> ActivityPoint? in
            guard !(500..<800).contains(second) else { return nil }
            return ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), distance: Double(second) * 10,
                speed: 10, power: ridden.power[second]
            )
        }
        points.append(ActivityPoint(time: start.addingTimeInterval(1_199), distance: 11_990, power: 250))
        let trace = ActivityAnalysis.trace(ActivitySeries(points: points, start: start), maxPoints: 120)
        #expect(trace.count <= 120)
        #expect(trace.count < 120)
        #expect(trace.allSatisfy { !(510..<790).contains($0.second) })
        #expect(trace.first?.power == 250)
        #expect(trace.first.flatMap(\.speed).map { abs($0 - 36) < 0.001 } == true)
        #expect(trace.last?.kilometers.map { abs($0 - 11.99) < 0.001 } == true)
    }

    @Test("The nearest point on the time or the distance axis")
    func sr_94bfc6e0_ak_whs8_nearestPoint() {
        let points = [
            ActivityAnalysis.TracePoint(second: 0, kilometers: 0),
            ActivityAnalysis.TracePoint(second: 600, kilometers: 5),
            ActivityAnalysis.TracePoint(second: 1_200, kilometers: nil)
        ]
        #expect(ActivityAnalysis.nearest(9, on: .time, in: points)?.second == 600)
        #expect(ActivityAnalysis.nearest(19, on: .time, in: points)?.second == 1_200)
        // Without a distance a point has no place on the distance axis.
        #expect(ActivityAnalysis.nearest(20, on: .distance, in: points)?.second == 600)
        #expect(ActivityAnalysis.nearest(1, on: .distance, in: [points[2]]) == nil)
    }

    @Test("The map line is thinned but keeps its end, and finds the position for a second")
    func sr_94bfc6e0_ak_ggkz_routeThinning() {
        let ride = series(seconds: 5_001)
        let route = ActivityAnalysis.route(ride, maxPoints: 100)
        #expect(route.count <= 101)
        #expect(route.first?.second == 0)
        #expect(route.last?.second == 5_000)
        #expect(ActivityAnalysis.route(series(seconds: 50, positions: false)).isEmpty)
        let near = ActivityAnalysis.position(at: 2_480, in: route)
        let expected = route.min { abs($0.second - 2_480) < abs($1.second - 2_480) }
        #expect(near == expected)
        #expect(ActivityAnalysis.position(at: -10, in: route)?.second == 0)
        #expect(ActivityAnalysis.position(at: 99_999, in: route)?.second == 5_000)
        #expect(ActivityAnalysis.position(at: 0, in: []) == nil)
    }

    // MARK: - Same route

    private func coordinate(_ north: Double, _ east: Double = 0) -> ActivityComparisons.Coordinate {
        // Meters north and east of 48° N 11° E.
        ActivityComparisons.Coordinate(
            latitude: 48 + north / 111_195, longitude: 11 + east / (111_195 * cos(48 * .pi / 180))
        )
    }

    @Test("Distances between positions")
    func sr_94bfc6e0_ak_ggkz_haversine() {
        let meters = ActivityComparisons.meters(coordinate(0), coordinate(1_000))
        #expect(abs(meters - 1_000) < 2)
        let east = ActivityComparisons.meters(coordinate(0), coordinate(0, 500))
        #expect(abs(east - 500) < 2)
    }

    /// The route through `corners` (meters north, east), its track every 50 m along the way.
    private func loop(_ corners: [(Double, Double)]) -> ActivityComparisons.RouteKey {
        let track = ActivityComparisons.track(corners.map { coordinate($0.0, $0.1) })
        let length = zip(track, track.dropFirst()).map { ActivityComparisons.meters($0, $1) }.reduce(0, +)
        return ActivityComparisons.RouteKey(
            start: track[0], halfway: track[track.count / 2], distanceMeters: length, track: track
        )
    }

    /// A 40 km square loop, 10 km north first.
    private let square: [(Double, Double)] = [(0, 0), (10_000, 0), (10_000, 10_000), (0, 10_000), (0, 0)]

    @Test("Same start, similar distance and tracks on each other make the same route")
    func sr_bc1cdd13_ak_qscy_sameRoute() {
        let route = loop(square)
        // GPS a little off: 200 m later at the start, 60 m beside the road all the way.
        let other = loop([(200, 60), (10_000, 60), (10_060, 10_000), (60, 10_000), (60, 60)])
        #expect(ActivityComparisons.isSameRoute(route, other))
        #expect(ActivityComparisons.isSameRoute(other, route))
        var longer = other
        longer.distanceMeters = route.distanceMeters * 1.2
        #expect(!ActivityComparisons.isSameRoute(route, longer))
        let elsewhere = loop(square.map { ($0.0 + 500, $0.1) })
        #expect(!ActivityComparisons.isSameRoute(route, elsewhere))
        var untracked = route
        untracked.track = []
        #expect(!ActivityComparisons.isSameRoute(route, untracked))
    }

    @Test("A short detour off the route keeps it the same route")
    func sr_bc1cdd13_ak_xvs7_shortDetour() {
        let route = loop(square)
        // 400 m into a field and back halfway up the first side: 500 m off the road, 1.2 %.
        let detour = loop([
            (0, 0), (5_000, 0), (5_000, -400), (5_000, 0), (10_000, 0), (10_000, 10_000), (0, 10_000), (0, 0)
        ])
        #expect(ActivityComparisons.isSameRoute(route, detour))
        #expect(ActivityComparisons.isSameRoute(detour, route))
    }

    @Test("Another road for more than 1 km, or more than 2 % off in all, is another route")
    func sr_bc1cdd13_ak_mh3k_anotherRoad() {
        let route = loop(square)
        // A parallel road 600 m to the west from km 2 to km 6.
        let parallel = loop([(0, 0), (2_000, 0), (2_000, -600), (6_000, -600), (6_000, 0), (10_000, 0),
                             (10_000, 10_000), (0, 10_000), (0, 0)])
        #expect(!ActivityComparisons.isSameRoute(route, parallel))
        #expect(!ActivityComparisons.isSameRoute(parallel, route))
        // Three detours of 500 m off the road, one on each of the first three sides: each short,
        // 3.5 % together.
        let detours = loop([
            (0, 0), (5_000, 0), (5_000, -400), (5_000, 0), (10_000, 0),
            (10_000, 5_000), (10_400, 5_000), (10_000, 5_000), (10_000, 10_000),
            (5_000, 10_000), (5_000, 10_400), (5_000, 10_000), (0, 10_000), (0, 0)
        ])
        #expect(!ActivityComparisons.isSameRoute(route, detours))
    }

    @Test("The same loop the other way round is another route")
    func sr_bc1cdd13_ak_m1gr_otherWayRound() {
        #expect(!ActivityComparisons.isSameRoute(loop(square), loop(square.reversed())))
    }

    @Test("A track is a position every 50 m along the way, the last one included")
    func sr_bc1cdd13_ak_qscy_track() {
        let track = ActivityComparisons.track([coordinate(0), coordinate(120), coordinate(120, 80)])
        // 200 m: 0, 50, 100, 150 (30 m along the second leg), 200.
        #expect(track.count == 5)
        #expect(ActivityComparisons.meters(track[3], coordinate(120, 30)) < 1)
        #expect(ActivityComparisons.meters(track[4], coordinate(120, 80)) < 1)
        #expect(ActivityComparisons.track([]).isEmpty)
    }

    @Test("The route key: first position and the position at half the distance")
    func sr_bc1cdd13_ak_qscy_routeKey() {
        let ride = series(seconds: 1_001)
        let key = ActivityComparisons.routeKey(ride, distanceMeters: 10_000)
        #expect(key?.start.latitude == 48)
        // Half of 10 km is reached at second 500, 5 km north.
        #expect(key.map { abs(ActivityComparisons.meters($0.halfway, coordinate(5_000))) < 2 } == true)
        // 10 km north: a position every 50 m.
        #expect(key.map { abs($0.track.count - 201) <= 1 } == true)
        #expect(ActivityComparisons.routeKey(ride, distanceMeters: nil) == nil)
        #expect(ActivityComparisons.routeKey(series(seconds: 10, positions: false), distanceMeters: 100) == nil)
    }

    @Test("Other rides on the same route, newest first; rides without one stay out")
    func sr_bc1cdd13_ak_fhm3_sameRouteList() {
        let route = loop(square)
        let current = ActivityComparisons.Ride(id: UUID(), date: start, route: route)
        let old = ActivityComparisons.Ride(id: UUID(), date: start.addingTimeInterval(-86_400 * 300), route: route)
        let recent = ActivityComparisons.Ride(id: UUID(), date: start.addingTimeInterval(-86_400), route: route)
        let indoor = ActivityComparisons.Ride(id: UUID(), date: start.addingTimeInterval(-3_600))
        let rides = [old, current, indoor, recent]
        #expect(ActivityComparisons.sameRoute(as: current, among: rides).map(\.id) == [recent.id, old.id])
        #expect(ActivityComparisons.sameRoute(as: indoor, among: rides).isEmpty)
    }

    @Test("Evaluating an imported ride decodes its series once and finds bests and route")
    func sr_94bfc6e0_ak_yp1q_evaluateImported() throws {
        let data = try series(seconds: 1_300).encoded()
        let ride = ActivityComparisons.evaluate(ActivityComparisons.Input(
            id: UUID(), date: start, movingSeconds: 1_300, recording: .activity(data)
        ))
        #expect(ride.bests.twentyMinutes == 200)
        #expect(ride.distanceMeters == 12_990)
        #expect(ride.route != nil)
        let broken = ActivityComparisons.evaluate(ActivityComparisons.Input(
            id: UUID(), date: start, recording: .activity(Data([9, 9]))
        ))
        #expect(broken.bests.isEmpty)
        #expect(broken.route == nil)
    }

    // MARK: - Best notes

    @Test("Best so far, best since a ride long ago, nothing for a recent better one")
    func sr_94bfc6e0_ak_yp1q_bestNotes() {
        let day: TimeInterval = 86_400
        let bests = RideBests.Bests(fiveSeconds: 800, oneMinute: 400, fiveMinutes: 300, twentyMinutes: 260)
        let rides = [
            // Better 5 min in May, long ago.
            ActivityComparisons.Ride(
                id: UUID(), date: start.addingTimeInterval(-200 * day),
                bests: RideBests.Bests(fiveSeconds: 700, oneMinute: 380, fiveMinutes: 310)
            ),
            // Better 1 min last week.
            ActivityComparisons.Ride(
                id: UUID(), date: start.addingTimeInterval(-7 * day),
                bests: RideBests.Bests(fiveSeconds: 750, oneMinute: 420, fiveMinutes: 280)
            ),
            // Later rides don't count.
            ActivityComparisons.Ride(
                id: UUID(), date: start.addingTimeInterval(day), bests: RideBests.Bests(fiveSeconds: 1_000)
            )
        ]
        let notes = ActivityComparisons.bestNotes(bests, riddenAt: start, rides: rides)
        #expect(notes[5] == .bestSoFar)
        #expect(notes[60] == nil)
        #expect(notes[300] == .bestSince(start.addingTimeInterval(-200 * day)))
        // No earlier ride had 20 minutes: nothing to compare with.
        #expect(notes[1_200] == nil)
        #expect(ActivityComparisons.bestNotes(bests, riddenAt: start, rides: []).isEmpty)
    }
}
