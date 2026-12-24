import Foundation
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #592: reading FIT, GPX and TCX activity files and Strava's `activities.csv`.
@Suite("ActivityFileReader")
struct ActivityFileReaderTests {

    // 2025-06-01 06:00:30 UTC; its FIT time ends in 0b11110, so the compressed timestamps below
    // roll over.
    static let startFit: UInt64 = 1_117_692_030
    static let start = Date(timeIntervalSince1970: 1_748_757_630)

    /// A device-like FIT file: a little-endian record type with a developer field, a second record
    /// type read through compressed timestamps, two laps and a big-endian session.
    static func deviceFile() -> FitFileFixture {
        var fit = FitFileFixture()
        fit.define(local: 0, global: 0, fields: [.init(0, 1, 0x00), .init(4, 4, 0x86)])
        fit.data(local: 0, [4, startFit])
        fit.define(
            local: 1, global: 20,
            fields: [
                .init(253, 4, 0x86), .init(0, 4, 0x85), .init(1, 4, 0x85), .init(2, 2, 0x84),
                .init(3, 1, 0x02), .init(4, 1, 0x02), .init(5, 4, 0x86), .init(6, 2, 0x84), .init(7, 2, 0x84)
            ],
            developerFields: [.init(0, 2, 0)]
        )
        // 48.1351° / 11.5820° in semicircles, 520 m, 150 bpm, 90 rpm, 0 m, 8 m/s, 200 W.
        fit.data(local: 1, [startFit, 574_274_112, 138_178_642, 5_100, 150, 90, 0, 8_000, 200, 0xABCD])
        fit.data(local: 1, [startFit + 1, 574_274_112, 138_178_642, 5_110, 151, 91, 800, 8_000, 210, 0xABCD])
        // No timestamp field: its time comes from the compressed header.
        fit.define(local: 2, global: 20, fields: [.init(3, 1, 0x02), .init(7, 2, 0x84), .init(5, 4, 0x86)])
        fit.data(local: 2, [152, 220, 1_600], compressedTimeOffset: UInt8((startFit + 2) & 0x1F))
        fit.data(local: 2, [153, 0xFFFF, 2_400], compressedTimeOffset: UInt8((startFit + 3) & 0x1F))
        fit.define(local: 3, global: 19, fields: [.init(253, 4, 0x86), .init(2, 4, 0x86)])
        fit.data(local: 3, [startFit + 2, startFit])
        fit.data(local: 3, [startFit + 4, startFit + 2])
        fit.define(
            local: 4, global: 18,
            fields: [
                .init(253, 4, 0x86), .init(2, 4, 0x86), .init(5, 1, 0x00), .init(6, 1, 0x00),
                .init(7, 4, 0x86), .init(8, 4, 0x86), .init(9, 4, 0x86), .init(11, 2, 0x84),
                .init(16, 1, 0x02), .init(17, 1, 0x02), .init(18, 1, 0x02), .init(20, 2, 0x84),
                .init(21, 2, 0x84), .init(22, 2, 0x84)
            ],
            bigEndian: true
        )
        // cycling / road, 4 s elapsed, 3.5 s moving, 24 m, 5 kcal, 151/153 bpm, 90 rpm, 210/220 W, 3 m.
        fit.data(local: 4, [startFit + 4, startFit, 2, 7, 4_000, 3_500, 2_400, 5, 151, 153, 90, 210, 220, 3])
        return fit
    }

    @Test("A device FIT file gives its points, laps and session")
    func sr_99a1f0b0_ak_b4dt_readsDeviceFit() throws {
        let content = try FitActivityDecoder.decode(Self.deviceFile().file())
        #expect(content.points.map(\.time) == (0..<4).map { Self.start.addingTimeInterval(TimeInterval($0)) })
        let first = try #require(content.points.first)
        #expect(abs((first.latitude ?? 0) - 48.1351) < 1e-6)
        #expect(abs((first.longitude ?? 0) - 11.5820) < 1e-6)
        #expect(first.altitude == 520)
        #expect(first.heartRate == 150)
        #expect(first.cadence == 90)
        #expect(first.speed == 8)
        #expect(first.power == 200)
        // After the developer field, the next record still reads right.
        #expect(content.points[1].distance == 8)
        #expect(content.points[1].power == 210)
        #expect(content.points[2].heartRate == 152)
        #expect(content.points[2].power == 220)
        #expect(content.points[2].latitude == nil)
        #expect(content.points[3].power == nil)
        #expect(content.lapStarts == [Self.start, Self.start.addingTimeInterval(2)])
        #expect(content.start == Self.start)
        #expect(content.fileSport == .ride)
        #expect(content.elapsedSeconds == 4)
        #expect(content.movingSeconds == 3.5)
        #expect(content.distanceMeters == 24)
        #expect(content.calories == 5)
        #expect(content.averageHeartRate == 151)
        #expect(content.maxHeartRate == 153)
        #expect(content.averageCadence == 90)
        #expect(content.averagePower == 210)
        #expect(content.maxPower == 220)
        #expect(content.ascentMeters == 3)
    }

    @Test("A 12-byte header, a cut-off file and a chained second file still read")
    func sr_99a1f0b0_ak_b4dt_toleratesRealWorldFraming() throws {
        let short = try FitActivityDecoder.decode(Self.deviceFile().file(headerSize: 12))
        #expect(short.points.count == 4)

        let full = Self.deviceFile().file()
        let cut = full.prefix(full.count - 40)
        let partial = try FitActivityDecoder.decode(cut)
        #expect(partial.points.count == 4)
        #expect(partial.elapsedSeconds == nil)   // the session was in the cut part

        var second = FitFileFixture()
        second.define(local: 0, global: 20, fields: [.init(253, 4, 0x86), .init(7, 2, 0x84)])
        second.data(local: 0, [Self.startFit + 10, 300])
        let chained = try FitActivityDecoder.decode(full + second.file())
        #expect(chained.points.count == 5)
        #expect(chained.points.last?.power == 300)
    }

    @Test("Courses and non-FIT bytes are refused")
    func sr_99a1f0b0_ak_b4dt_refusesOtherFiles() {
        var course = FitFileFixture()
        course.define(local: 0, global: 0, fields: [.init(0, 1, 0x00)])
        course.data(local: 0, [6])
        #expect(throws: FitActivityDecoder.DecodeError.notAnActivity) {
            try FitActivityDecoder.decode(course.file())
        }
        #expect(throws: FitActivityDecoder.DecodeError.notFit) {
            try FitActivityDecoder.decode(Data("hello world, not a fit file".utf8))
        }
        #expect(throws: ActivityFileReader.ReadError.notAnActivity) {
            try ActivityFileReader.read(course.file(), fileName: "course.fit")
        }
        #expect(throws: ActivityFileReader.ReadError.unsupportedFile) {
            try ActivityFileReader.read(Data(), fileName: "photo.jpg")
        }
        #expect(throws: ActivityFileReader.ReadError.damaged) {
            try ActivityFileReader.read(Data("garbage".utf8), fileName: "ride.fit")
        }
    }

    @Test("Capybara's own FIT export reads back as an indoor ride")
    func sr_99a1f0b0_ak_b4dt_readsCapybaraExport() throws {
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let samples = (0..<60).map { second in
            FitWorkout.Sample(
                time: start.addingTimeInterval(TimeInterval(second)), heartRate: 140, power: 200 + second,
                cadence: 88, speed: 9, distance: Double(second + 1) * 9
            )
        }
        let workout = FitWorkout(
            activity: .indoorCycling, start: start, end: start.addingTimeInterval(60), samples: samples
        )
        let activity = try ActivityFileReader.read(FitEncoder.encode(workout), fileName: "Ride.fit")
        #expect(activity.sport == .indoorRide)
        #expect(activity.start == start)
        #expect(activity.elapsedSeconds == 60)
        #expect(activity.distanceMeters == 540)
        #expect(activity.maxPower == 259)
        #expect(activity.source == .file)
        let series = try #require(activity.seriesData.flatMap(ActivitySeries.init(data:)))
        #expect(series.count == 60)
        #expect(series.power.first == 200)
        #expect(series.speed.first == 9_000)
        #expect(!series.hasRoute)
    }

    @Test("A gzipped GPX track reads with its summary worked out from the points")
    func sr_99a1f0b0_ak_ymbw_readsGzippedGPX() throws {
        let gzipped = try #require(Data(base64Encoded: Self.gzippedGPX))
        #expect(Gzip.isGzip(gzipped))
        let activity = try ActivityFileReader.read(gzipped, fileName: "activities/77.gpx.gz")
        #expect(activity.fileFormat == .gpx)
        #expect(activity.sport == .ride)
        #expect(activity.name == "Gz Ride")
        #expect(activity.start == Date(timeIntervalSince1970: 1_748_847_600))
        #expect(activity.elapsedSeconds == 10)
        #expect(abs((activity.distanceMeters ?? 0) - 111.19) < 0.1)
        #expect(activity.ascentMeters == 4)
        #expect(activity.movingSeconds == 10)
        let series = try #require(activity.seriesData.flatMap(ActivitySeries.init(data:)))
        #expect(series.count == 11)
        #expect(series.hasRoute)
        #expect(series.altitude.last == 5_040)
    }

    @Test("A GPX file with Garmin extensions gives heart rate, cadence and power")
    func sr_99a1f0b0_ak_ymbw_readsGPXExtensions() throws {
        let content = try GPXActivityParser.parse(Data(Self.gpx.utf8))
        #expect(content.name == "Evening Run")
        #expect(content.sportName == "running")
        #expect(content.points.count == 2)   // the point without a time is skipped
        #expect(content.points[0].heartRate == 120)
        #expect(content.points[0].cadence == 80)
        #expect(content.points[1].power == 250)
        #expect(content.points[1].time == Date(timeIntervalSince1970: 1_748_890_805.5))
        let activity = try ActivityFileReader.read(Data(Self.gpx.utf8), fileName: "run.gpx")
        #expect(activity.sport == .run)
        #expect(activity.seriesData == nil)   // other sports keep their summary only
        #expect(activity.averageHeartRate == 125)
    }

    /// A GPX of two tracks, the later one first, written a day after the ride; the first
    /// points have no fix and no type names the sport.
    static let untypedGPX = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Health" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><time>2025-06-03T08:00:00Z</time></metadata>
          <trk><name>Later</name><trkseg>
            <trkpt lat="48.1010" lon="11.5000"><time>2025-06-02T07:10:00</time></trkpt>
            <trkpt lat="48.1020" lon="11.5000"><time>2025-06-02T07:11:00</time></trkpt>
          </trkseg></trk>
          <trk><trkseg>
            <trkpt lat="0" lon="0"><time>2025-06-02T07:00:00</time></trkpt>
            <trkpt lat="48.1000" lon="11.5000"><time>2025-06-02T07:01:00</time></trkpt>
          </trkseg></trk>
        </gpx>
        """

    @Test("Issue #1116: a GPX starts at its first point, oldest first, zone-less times are UTC, 0° 0° is no fix")
    func sr_99a1f0b0_ak_r7qr_gpxStartAndPoints() throws {
        let content = try GPXActivityParser.parse(Data(Self.untypedGPX.utf8))
        let seven = Date(timeIntervalSince1970: 1_748_847_600)   // 2 June 2025, 07:00 UTC
        #expect(content.start == seven)
        #expect(content.points.map(\.time) == [0, 60, 600, 660].map { seven.addingTimeInterval($0) })
        #expect(content.points[0].latitude == nil)
        #expect(content.points[0].longitude == nil)
        #expect(content.points[1].latitude == 48.1)
        // Without timed points the file's own time stands in.
        let untimed = try GPXActivityParser.parse(Data("""
            <gpx><metadata><time>2025-06-03T08:00:00Z</time></metadata></gpx>
            """.utf8))
        #expect(untimed.start == seven.addingTimeInterval(25 * 3_600))
        #expect(ElementCollector.lacksZone("2025-06-02T07:00:00.5"))
        #expect(!ElementCollector.lacksZone("2025-06-02T07:00:00+02:00"))
        #expect(!ElementCollector.lacksZone("2025-06-02T07:00:00Z"))
    }

    @Test("Issue #1116: a file that names no sport keeps its series and can be counted as a ride")
    func sr_99a1f0b0_ak_r7qr_untypedKeepsSeries() throws {
        let parsed = try ActivityFileReader.read(Data(Self.untypedGPX.utf8), fileName: "health.gpx")
        #expect(parsed.sport == .other)
        #expect(parsed.seriesData != nil)
        #expect(parsed.elapsedSeconds == 660)
        // A run keeps its summary only, as before.
        #expect(try ActivityFileReader.read(Data(Self.gpx.utf8), fileName: "run.gpx").seriesData == nil)

        let container = try TestSchema.makeContainer()
        let saved = try ActivityImport.insert([parsed], refreshing: [], into: container.mainContext)
        let activity = try #require(saved.first)
        #expect(activity.canCountAsRide)
        activity.countAsRide()
        #expect(activity.sport == .ride)
        #expect(!activity.canCountAsRide)

        #expect(ActivitySport.fromName("Gravel-Fahrt") == .ride)
        #expect(ActivitySport.fromName("Eislaufen") == .other)
        #expect(ActivitySport.fromName("Tourenskilauf") == .other)
        #expect(ActivitySport.fromName("Skilanglauf") == .other)
        #expect(ActivitySport.fromName("Lauf") == .run)
    }

    @Test("A TCX file with blanks before its XML declaration reads its laps and points")
    func sr_99a1f0b0_ak_ymbw_readsTCX() throws {
        let content = try TCXActivityParser.parse(Data(Self.tcx.utf8))
        #expect(content.sportName == "Biking")
        #expect(content.start == Date(timeIntervalSince1970: 1_748_937_600))
        #expect(content.lapStarts.count == 2)
        #expect(content.movingSeconds == 25)
        #expect(content.distanceMeters == 230)
        #expect(content.calories == 12)
        #expect(content.notes == "Commute")
        #expect(content.points.count == 2)
        #expect(content.points[0].heartRate == 130)
        #expect(content.points[0].latitude == 47.5)
        #expect(content.points[0].distance == 0)
        #expect(content.points[1].power == 180)
        #expect(content.points[1].speed == 7.5)
        #expect(content.points[1].cadence == 85)
        let activity = try ActivityFileReader.read(Data(Self.tcx.utf8), fileName: "ride.tcx")
        #expect(activity.sport == .ride)
        #expect(activity.elapsedSeconds == 20)
    }

    @Test("The archive's CSV names the file's activity, and its type decides a generic file")
    func sr_99a1f0b0_ak_mr48_appliesArchiveIndex() throws {
        let index = StravaActivityIndex(csv: Self.csv)
        #expect(index.entries.count == 3)
        #expect(index.withoutFile.map(\.activityID) == ["3"])
        let entry = try #require(index.entry(forFile: "export_1/activities/1001.fit.gz"))
        #expect(entry.name == "Hill, repeats")
        #expect(entry.description == "Line one\nLine \"two\"")
        #expect(entry.type == "Virtual Ride")

        var generic = FitFileFixture()
        generic.define(local: 0, global: 20, fields: [.init(253, 4, 0x86), .init(7, 2, 0x84)])
        generic.data(local: 0, [Self.startFit, 150])
        generic.data(local: 0, [Self.startFit + 5, 160])
        let activity = try ActivityFileReader.read(generic.file(), fileName: "activities/1001.fit", archive: index)
        #expect(activity.sport == .indoorRide)
        #expect(activity.name == "Hill, repeats")
        #expect(activity.externalID == "1001")
        #expect(activity.source == .stravaArchive)
        #expect(activity.elapsedSeconds == 5)
        #expect(activity.averagePower == 155)
    }

    @Test("A German archive's columns are found as well")
    func sr_99a1f0b0_ak_mr48_readsGermanHeader() {
        let csv = "\u{FEFF}Aktivitäts-ID,Aktivitätsdatum,Name der Aktivität,Aktivitätsart,Beschreibung der Aktivität,Dateiname\r\n"
            + "9,\"1. Juni 2025, 06:00:30\",Morgenrunde,Radfahrt,,activities/9.gpx\r\n"
        let index = StravaActivityIndex(csv: csv)
        let entry = index.entry(forFile: "9.gpx")
        #expect(entry?.name == "Morgenrunde")
        #expect(entry?.type == "Radfahrt")
        #expect(ActivitySport.fromName("Radfahrt") == .ride)
        #expect(ActivitySport.fromName("Virtuelle Radfahrt") == .indoorRide)
        #expect(ActivitySport.fromName("Krafttraining") == .strength)
        #expect(ActivitySport.fromName("Wanderung") == .hike)
        #expect(ActivitySport.fromName("Kajak") == .other)
        #expect(ActivitySport.fromName(" ") == nil)
    }

    @Test("The file's sport wins over the archive's, except a generic one")
    func sr_99a1f0b0_ak_mr48_sportPrecedence() {
        #expect(ActivitySport.resolve(fileSport: .indoorRide, archiveType: "Ride") == .indoorRide)
        #expect(ActivitySport.resolve(fileSport: nil, archiveType: "Run") == .run)
        #expect(ActivitySport.resolve(fileSport: .other, archiveType: "Hike") == .hike)
        #expect(ActivitySport.resolve(fileSport: nil, archiveType: nil) == .other)
        #expect(ActivitySport.fromFit(sport: 2, subSport: 58) == .indoorRide)
        #expect(ActivitySport.fromFit(sport: 10, subSport: 20) == .strength)
        #expect(ActivitySport.fromFit(sport: 0, subSport: nil) == nil)
        #expect(ActivitySport.fromFit(sport: 1, subSport: nil) == .run)
    }

    // MARK: - Fixtures

    /// `gzip` of a two-point GPX ride (2025-06-02 07:00:00 and :10 UTC, 0.001° north, 500 → 504 m).
    static let gzippedGPX = """
        H4sIAAAAAAAC/4WRUWvDIBDH3/MpxPdEDe1WgrFPW1/LlsHYm1iXShIVcyTpPv2MZWODssnB/e+8ux+nfL8MPZp0GI2zNWYF\
        xUhb5U7GtjV+aR7zHd6LjLd+QSpoCS7U+BmCnOTh+Ip/djKM4iw71vgM4CtC5nkuwHnXBvlulkK5gcQewshXZRWngl9+NbQy\
        DMam4lgzqrMe5EiaIFV3dMbCwwLarkgyMSwyxCF00SFu5aDF4QM9mZPmJEVrGi5eC3VRfVyIkxSldOhG3a4yaQ+ol1Djza6g\
        14NRn9Zi3wnBda/FltKCcrJKDiZCSlpuc3qX07Kh9xWl0d4iaL2Kbh19m8L+pmz+obBblCSveyUZP47ENxbZJwhJG6nnAQAA
        """

    static let gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Garmin Connect" xmlns="http://www.topografix.com/GPX/1/1"
             xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1"
             xmlns:pwr="http://www.garmin.com/xmlschemas/PowerExtension/v1">
          <metadata><time>2025-06-02T19:00:00Z</time></metadata>
          <trk>
            <name>Evening Run</name>
            <type>running</type>
            <trkseg>
              <trkpt lat="48.1" lon="11.5">
                <ele>510.2</ele><time>2025-06-02T19:00:00Z</time>
                <extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>120</gpxtpx:hr><gpxtpx:cad>80</gpxtpx:cad>
                </gpxtpx:TrackPointExtension></extensions>
              </trkpt>
              <trkpt lat="48.1001" lon="11.5"><ele>511</ele></trkpt>
              <trkpt lat="48.1002" lon="11.5">
                <ele>511.4</ele><time>2025-06-02T19:00:05.500Z</time>
                <extensions><pwr:PowerInWatts>250</pwr:PowerInWatts>
                <gpxtpx:TrackPointExtension><gpxtpx:hr>130</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>
              </trkpt>
            </trkseg>
          </trk>
        </gpx>
        """

    static let tcx = """
              <?xml version="1.0" encoding="UTF-8"?>
        <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"
            xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2">
          <Activities>
            <Activity Sport="Biking">
              <Id>2025-06-03T08:00:00Z</Id>
              <Lap StartTime="2025-06-03T08:00:00Z">
                <TotalTimeSeconds>15</TotalTimeSeconds><DistanceMeters>130</DistanceMeters><Calories>7</Calories>
                <Track>
                  <Trackpoint>
                    <Time>2025-06-03T08:00:00Z</Time>
                    <Position><LatitudeDegrees>47.5</LatitudeDegrees><LongitudeDegrees>9.5</LongitudeDegrees></Position>
                    <AltitudeMeters>400</AltitudeMeters><DistanceMeters>0</DistanceMeters>
                    <HeartRateBpm><Value>130</Value></HeartRateBpm>
                  </Trackpoint>
                </Track>
              </Lap>
              <Lap StartTime="2025-06-03T08:00:15Z">
                <TotalTimeSeconds>10</TotalTimeSeconds><DistanceMeters>100</DistanceMeters><Calories>5</Calories>
                <Track>
                  <Trackpoint>
                    <Time>2025-06-03T08:00:20Z</Time>
                    <DistanceMeters>230</DistanceMeters><Cadence>85</Cadence>
                    <Extensions><ns3:TPX><ns3:Speed>7.5</ns3:Speed><ns3:Watts>180</ns3:Watts></ns3:TPX></Extensions>
                  </Trackpoint>
                </Track>
              </Lap>
              <Notes>Commute</Notes>
            </Activity>
          </Activities>
        </TrainingCenterDatabase>
        """

    static let csv = """
        Activity ID,Activity Date,Activity Name,Activity Type,Activity Description,Elapsed Time,Distance,Filename
        1001,"Jun 1, 2025, 6:00:30 AM","Hill, repeats",Virtual Ride,"Line one
        Line ""two\""",5,0.1,activities/1001.fit.gz
        1002,"Jun 2, 2025, 7:00:00 AM",Gz Ride,Ride,,10,0.1,activities/77.gpx.gz
        3,"Jun 3, 2025, 7:00:00 AM",Manual,Ride,,600,1,

        """
}

/// Writes FIT files byte by byte for the decoder tests, including what `FitEncoder` never writes:
/// big-endian definitions, compressed timestamps, developer fields and signed fields.
struct FitFileFixture {
    struct Field {
        let number: UInt8
        let size: UInt8
        let baseType: UInt8

        init(_ number: UInt8, _ size: UInt8, _ baseType: UInt8) {
            self.number = number
            self.size = size
            self.baseType = baseType
        }
    }

    private(set) var records: [UInt8] = []
    private var bigEndian: [UInt8: Bool] = [:]
    private var sizes: [UInt8: [UInt8]] = [:]

    mutating func define(
        local: UInt8, global: UInt16, fields: [Field], developerFields: [Field] = [], bigEndian: Bool = false
    ) {
        records.append(0x40 | (developerFields.isEmpty ? 0 : 0x20) | local)
        records.append(0)
        records.append(bigEndian ? 1 : 0)
        records += bigEndian ? [UInt8(global >> 8), UInt8(global & 0xFF)] : [UInt8(global & 0xFF), UInt8(global >> 8)]
        records.append(UInt8(fields.count))
        for field in fields { records += [field.number, field.size, field.baseType] }
        if !developerFields.isEmpty {
            records.append(UInt8(developerFields.count))
            for field in developerFields { records += [field.number, field.size, field.baseType] }
        }
        self.bigEndian[local] = bigEndian
        sizes[local] = fields.map(\.size) + developerFields.map(\.size)
    }

    /// One data message, `values` in field order (developer fields last), each written in its
    /// field's size; signed values as their bit pattern.
    mutating func data(local: UInt8, _ values: [UInt64], compressedTimeOffset: UInt8? = nil) {
        if let offset = compressedTimeOffset {
            records.append(0x80 | (local << 5) | (offset & 0x1F))
        } else {
            records.append(local)
        }
        let big = bigEndian[local] ?? false
        for (value, size) in zip(values, sizes[local] ?? []) {
            let bytes = (0..<Int(size)).map { UInt8((value >> (8 * UInt64($0))) & 0xFF) }
            records += big ? bytes.reversed() : bytes
        }
    }

    func file(headerSize: UInt8 = 14) -> Data {
        var header: [UInt8] = [headerSize, 0x20, 0x54, 0x08]
        let size = UInt32(records.count)
        header += [UInt8(size & 0xFF), UInt8((size >> 8) & 0xFF), UInt8((size >> 16) & 0xFF), UInt8(size >> 24)]
        header += Array(".FIT".utf8)
        if headerSize == 14 { header += [0, 0] }
        return Data(header + records + [0, 0])
    }
}
