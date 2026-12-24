import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #891: a damaged or crafted activity file can neither stop the app nor put absurd figures
/// into the statistics.
@Suite("ActivityPlausibility")
struct ActivityPlausibilityTests {

    static let now = Date(timeIntervalSince1970: 1_796_122_800)  // 2026-12-01

    static func tcx(distance: String, trackpoints: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2">
          <Activities><Activity Sport="Biking">
            <Id>2025-06-01T08:00:00Z</Id>
            <Lap StartTime="2025-06-01T08:00:00Z">
              <TotalTimeSeconds>3600</TotalTimeSeconds><DistanceMeters>\(distance)</DistanceMeters>
              <Track>\(trackpoints)</Track>
            </Lap>
          </Activity></Activities>
        </TrainingCenterDatabase>
        """
    }

    static func trackpoint(_ time: String, heartRate: String = "130", latitude: Double = 48.1) -> String {
        """
        <Trackpoint><Time>\(time)</Time>
          <Position><LatitudeDegrees>\(latitude)</LatitudeDegrees><LongitudeDegrees>11.5</LongitudeDegrees></Position>
          <HeartRateBpm><Value>\(heartRate)</Value></HeartRateBpm>
        </Trackpoint>
        """
    }

    static func read(_ text: String, name: String = "ride.tcx") throws -> ParsedActivity {
        try ActivityFileReader.read(Data(text.utf8), fileName: name, now: now)
    }

    @Test("A distance of 1e30 meters is dropped and the ride's route is worked out without stopping")
    func sr_68a98519_ak_g33r_hugeDistance() throws {
        let file = Self.tcx(
            distance: "1e30",
            trackpoints: Self.trackpoint("2025-06-01T08:00:00Z")
                + Self.trackpoint("2025-06-01T08:00:10Z", latitude: 48.1001)
        )
        let activity = try Self.read(file)
        #expect(activity.distanceMeters != 1e30)
        #expect(activity.movingSeconds == 3_600)
        #expect(activity.averageHeartRate == 130)
        let series = try #require(activity.seriesData.flatMap(ActivitySeries.init(data:)))
        // A distance stored before the limits gives no route instead of stopping the app.
        #expect(ActivityComparisons.routeKey(series, distanceMeters: 1e30) == nil)
        #expect(ActivityComparisons.routeKey(series, distanceMeters: 1_000) != nil)
        #expect(RideFingerprint.make(seriesData: try #require(activity.seriesData), distanceMeters: 1e30) != nil)
    }

    @Test("Power, heart rate and cadence nobody reaches are dropped, the points are kept")
    func sr_68a98519_ak_v83k_absurdPointValues() throws {
        let start = Date(timeIntervalSince1970: 1_748_764_800)
        var content = ActivityFileContent()
        content.start = start
        content.points = [
            ActivityPoint(time: start, heartRate: 300, cadence: 90, power: 5_000),
            ActivityPoint(time: start.addingTimeInterval(1), heartRate: 140, cadence: 300, power: 250),
            ActivityPoint(time: start.addingTimeInterval(2), heartRate: 1_000_000_000, power: -5)
        ]
        content.maxPower = 65_534
        content.calories = 9_000_000
        let result = ActivityPlausibility.sanitized(content, now: Self.now)
        #expect(result.points.count == 3)
        #expect(result.points.map(\.power) == [nil, 250, nil])
        #expect(result.points.map(\.heartRate) == [nil, 140, nil])
        #expect(result.points.map(\.cadence) == [90, nil, nil])
        #expect(result.maxPower == nil)
        #expect(result.calories == nil)

        // In a file: 1e19 W would once have stopped the reader.
        let gpx = """
            <?xml version="1.0"?>
            <gpx version="1.1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"
                 xmlns:pwr="http://www.garmin.com/xmlschemas/PowerExtension/v1">
              <trk><type>cycling</type><trkseg>
                <trkpt lat="48.1" lon="11.5"><time>2025-06-01T08:00:00Z</time>
                  <extensions><pwr:PowerInWatts>1e19</pwr:PowerInWatts>
                  <gpxtpx:TrackPointExtension><gpxtpx:hr>1e19</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>
                </trkpt>
                <trkpt lat="48.1001" lon="11.5"><time>2025-06-01T08:00:01Z</time>
                  <extensions><pwr:PowerInWatts>200</pwr:PowerInWatts></extensions>
                </trkpt>
              </trkseg></trk>
            </gpx>
            """
        let activity = try Self.read(gpx, name: "ride.gpx")
        #expect(activity.maxPower == 200)
        #expect(activity.maxHeartRate == nil)
    }

    @Test("Points dated before 1990 or more than a day ahead are dropped")
    func sr_68a98519_ak_bjrp_implausibleDates() throws {
        let file = Self.tcx(
            distance: "1000",
            trackpoints: Self.trackpoint("0001-01-01T00:00:00Z")
                + Self.trackpoint("2025-06-01T08:00:00Z")
                + Self.trackpoint("2025-06-01T08:00:01Z", latitude: 48.1001)
                + Self.trackpoint("9999-01-01T00:00:00Z")
        )
        let activity = try Self.read(file)
        let series = try #require(activity.seriesData.flatMap(ActivitySeries.init(data:)))
        #expect(series.count == 2)
        #expect(activity.start == Date(timeIntervalSince1970: 1_748_764_800))

        var content = ActivityFileContent()
        content.start = Date(timeIntervalSince1970: 0)
        content.points = [ActivityPoint(time: Self.now.addingTimeInterval(3 * 86_400))]
        let result = ActivityPlausibility.sanitized(content, now: Self.now)
        #expect(result.start == nil)
        #expect(result.points.isEmpty)
    }

    @Test("A route that jumps across the globe every second keeps at most 40,000 positions")
    func sr_68a98519_ak_rj1p_trackStaysBounded() {
        let positions = (0..<86_400).map { second in
            ActivityComparisons.Coordinate(latitude: 0, longitude: second.isMultiple(of: 2) ? 0 : 179.9)
        }
        let track = ActivityComparisons.track(positions)
        #expect(track.count <= ActivityComparisons.maxTrackPositions)

        // Jumps of 30 km, each filled in, still end at the limit.
        let hops = (0..<10_000).map { ActivityComparisons.Coordinate(latitude: 0, longitude: Double($0 % 2) * 0.27) }
        #expect(ActivityComparisons.track(hops).count == ActivityComparisons.maxTrackPositions)

        // An ordinary ride is resampled as before: 1 km east along the equator, every 50 m.
        let ride = (0...100).map { ActivityComparisons.Coordinate(latitude: 0, longitude: Double($0) * 0.000_089_83) }
        #expect(abs(ActivityComparisons.track(ride).count - 21) <= 1)
    }

    @Test("A distance worked out from positions that jump across the globe is dropped")
    func sr_68a98519_ak_jrx5_figuresFromPoints() throws {
        let start = Date(timeIntervalSince1970: 1_748_764_800)  // 2025-06-01
        let formatter = ISO8601DateFormatter()
        let points = (0..<100).map { second in
            // Not 0° 0°: that is a missing fix, read without a position (issue #1116).
            let place = second.isMultiple(of: 2) ? #"lat="-33" lon="151""# : #"lat="48" lon="11""#
            let time = formatter.string(from: start.addingTimeInterval(TimeInterval(second)))
            return "<trkpt \(place)><time>\(time)</time></trkpt>"
        }.joined(separator: "\n")
        let file = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="Test" xmlns="http://www.topografix.com/GPX/1/1">
              <trk><type>cycling</type><trkseg>
            \(points)
              </trkseg></trk>
            </gpx>
            """
        let activity = try Self.read(file, name: "ride.gpx")
        #expect(activity.distanceMeters == nil)
        #expect(activity.start == start)
        // An ordinary ride keeps the distance worked out from its points.
        let ordinary = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="Test" xmlns="http://www.topografix.com/GPX/1/1">
              <trk><type>cycling</type><trkseg>
                <trkpt lat="48.1" lon="11.5"><time>2025-06-01T08:00:00Z</time></trkpt>
                <trkpt lat="48.101" lon="11.5"><time>2025-06-01T08:00:20Z</time></trkpt>
              </trkseg></trk>
            </gpx>
            """
        let distance = try #require(try Self.read(ordinary, name: "ride.gpx").distanceMeters)
        #expect(abs(distance - 111) < 2)
    }

    @Test("Numbers too large for a whole number are held at the largest one")
    func sr_68a98519_ak_bn0r_clampedWholeNumbers() {
        #expect(Int(clampingRounded: 1e30) == .max)
        #expect(Int(clampingRounded: -1e30) == .min)
        #expect(Int(clampingRounded: .nan) == 0)
        #expect(Int(clampingRounded: .infinity) == .max)
        #expect(Int(clampingRounded: 2.5) == 3)
        #expect(Int(clampingRounded: -2.5) == -3)
        #expect(Int.max.saturatingAdd(1) == .max)
        #expect(Int.min.saturatingAdd(-1) == .min)
        #expect(40.saturatingAdd(2) == 42)

        let segments = [
            RideSegment(name: "A", seconds: .max, mode: .free),
            RideSegment(name: "B", seconds: 60, mode: .free)
        ]
        #expect(segments.totalSeconds == .max)
        #expect(segments.startOffsets == [0, .max])
        #expect(IOSFormat.kilograms(1e19, locale: Locale(identifier: "en_US_POSIX")).isEmpty == false)
        #expect(IOSFormat.hold(1e19).isEmpty == false)
        #expect(IOSFormat.duration(1e19).isEmpty == false)
        #expect(RideSegment(name: "C", seconds: 60, mode: .erg, power: .init(1e30, 1e30)).ergTarget == .max)
    }
}
