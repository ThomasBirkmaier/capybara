import Foundation

/// What one activity file holds (issue #592), before it becomes a `ParsedActivity`: the file's
/// own summary where it has one, and its data points. All readers (`FitActivityDecoder`,
/// `GPXActivityParser`, `TCXActivityParser`) produce it.
nonisolated public struct ActivityFileContent: Equatable, Sendable {
    /// The sport the file names; nil when it names none or a generic one.
    public var fileSport: ActivitySport?
    /// The file's own sport name (GPX `<type>`, TCX `Sport`), used when `fileSport` is nil.
    public var sportName: String = ""
    public var name: String = ""
    public var notes: String = ""
    public var start: Date?
    public var elapsedSeconds: Double?
    public var movingSeconds: Double?
    public var distanceMeters: Double?
    public var ascentMeters: Double?
    public var averagePower: Int?
    public var maxPower: Int?
    public var averageHeartRate: Int?
    public var maxHeartRate: Int?
    public var averageCadence: Int?
    public var calories: Int?
    /// Oldest first.
    public var points: [ActivityPoint] = []
    /// The laps' start times, oldest first.
    public var lapStarts: [Date] = []

    public init() {}
}

/// Reads a GPX track (issue #592): Strava's own GPX export, Komoot, most apps. Track points with
/// time, position and elevation, and the Garmin `TrackPointExtension` (heart rate, cadence) and
/// `power` extensions where present. Points without a time are skipped.
nonisolated public enum GPXActivityParser {
    public static func parse(_ data: Data) throws -> ActivityFileContent {
        let delegate = GPXDelegate()
        try XMLActivityParsing.run(data, delegate: delegate, root: "gpx")
        return delegate.content
    }
}

/// Reads a Garmin Training Center file (TCX, issue #592): laps (start, timer time, distance,
/// calories) and track points (time, position, altitude, distance, heart rate, cadence, and the
/// `TPX` speed and watts extension).
nonisolated public enum TCXActivityParser {
    public static func parse(_ data: Data) throws -> ActivityFileContent {
        let delegate = TCXDelegate()
        try XMLActivityParsing.run(data, delegate: delegate, root: "TrainingCenterDatabase")
        var content = delegate.content
        if !delegate.lapTimes.isEmpty { content.movingSeconds = delegate.lapTimes.reduce(0, +) }
        if !delegate.lapDistances.isEmpty { content.distanceMeters = delegate.lapDistances.reduce(0, +) }
        if !delegate.lapCalories.isEmpty { content.calories = delegate.lapCalories.reduce(0, +) }
        content.start = delegate.lapStartTimes.first ?? delegate.activityID ?? content.points.first?.time
        content.lapStarts = delegate.lapStartTimes
        return content
    }
}

nonisolated enum XMLActivityParsing {
    nonisolated enum ParseError: Error, Equatable {
        case notXML
        case wrongRoot
    }

    /// Parses `data` with `delegate`. Leading whitespace is cut first: Strava's TCX files start
    /// with blanks before `<?xml`, which the parser refuses.
    static func run(_ data: Data, delegate: ElementCollector, root: String) throws {
        guard let first = data.firstIndex(of: UInt8(ascii: "<")) else { throw ParseError.notXML }
        let parser = XMLParser(data: data[first...])
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        let finished = parser.parse()
        guard delegate.rootName == root else { throw ParseError.wrongRoot }
        // A file cut off near its end still gives what was read before the cut.
        guard finished || !delegate.content.points.isEmpty else {
            throw parser.parserError ?? ParseError.notXML
        }
    }
}

/// The shared delegate base: tracks the element path and the text of the current element, and
/// hands each finished element to `end(_:parent:text:)`.
nonisolated class ElementCollector: NSObject, XMLParserDelegate {
    var content = ActivityFileContent()
    private(set) var rootName: String?
    private var path: [String] = []
    private var text = ""
    // `ISO8601DateFormatter` isn't Sendable; each parse uses its own pair.
    private let withFraction = ISO8601DateFormatter()
    private let withoutFraction = ISO8601DateFormatter()

    override init() {
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        withoutFraction.formatOptions = [.withInternetDateTime]
        super.init()
    }

    /// The element name without its namespace prefix (`gpxtpx:hr` → `hr`).
    private static func local(_ name: String) -> String {
        guard let colon = name.lastIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]
    ) {
        let name = Self.local(elementName)
        if rootName == nil { rootName = name }
        path.append(name)
        text = ""
        start(name, attributes: attributeDict)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        let name = Self.local(elementName)
        if !path.isEmpty { path.removeLast() }
        end(name, parent: path.last ?? "", text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        text = ""
    }

    func start(_ name: String, attributes: [String: String]) {}

    func end(_ name: String, parent: String, text: String) {}

    func date(_ text: String) -> Date? {
        withFraction.date(from: text) ?? withoutFraction.date(from: text)
    }

    static func number(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        return value
    }

    static func integer(_ text: String) -> Int? {
        number(text).map { Int($0.rounded()) }
    }
}

nonisolated final class GPXDelegate: ElementCollector {
    private var point: ActivityPoint?

    override func start(_ name: String, attributes: [String: String]) {
        guard name == "trkpt" || name == "rtept" else { return }
        var point = ActivityPoint(time: .distantPast)
        if let lat = attributes["lat"].flatMap(Self.number), let lon = attributes["lon"].flatMap(Self.number) {
            point.latitude = lat
            point.longitude = lon
        }
        self.point = point
    }

    // One case per element read.
    // swiftlint:disable:next cyclomatic_complexity
    override func end(_ name: String, parent: String, text: String) {
        if point != nil {
            switch name {
            case "trkpt", "rtept":
                if let point, point.time != .distantPast { content.points.append(point) }
                point = nil
            case "ele": point?.altitude = Self.number(text)
            case "time": point?.time = date(text) ?? .distantPast
            case "hr", "heartrate": point?.heartRate = Self.integer(text)
            case "cad", "cadence": point?.cadence = Self.integer(text)
            case "power", "watts", "PowerInWatts": point?.power = Self.integer(text)
            case "speed": point?.speed = Self.number(text)
            default: break
            }
            return
        }
        switch (name, parent) {
        case ("name", "trk"): content.name = text
        case ("desc", "trk"): content.notes = text
        case ("type", "trk"): content.sportName = text
        case ("time", "metadata"): content.start = content.start ?? date(text)
        default: break
        }
    }
}

nonisolated final class TCXDelegate: ElementCollector {
    private var point: ActivityPoint?
    private(set) var lapStartTimes: [Date] = []
    private(set) var lapTimes: [Double] = []
    private(set) var lapDistances: [Double] = []
    private(set) var lapCalories: [Int] = []
    private(set) var activityID: Date?
    private var activities = 0

    override func start(_ name: String, attributes: [String: String]) {
        switch name {
        case "Activity":
            activities += 1
            if activities == 1 { content.sportName = attributes["Sport"] ?? "" }
        case "Lap":
            if activities == 1, let start = attributes["StartTime"].flatMap({ self.date($0) }) {
                lapStartTimes.append(start)
            }
        case "Trackpoint":
            point = ActivityPoint(time: .distantPast)
        default:
            break
        }
    }

    // One case per element read.
    // swiftlint:disable:next cyclomatic_complexity
    override func end(_ name: String, parent: String, text: String) {
        // Only the first activity: a TCX file can hold a whole history.
        guard activities == 1 else { return }
        if point != nil {
            switch (name, parent) {
            case ("Trackpoint", _):
                if let point, point.time != .distantPast { content.points.append(point) }
                point = nil
            case ("Time", "Trackpoint"): point?.time = date(text) ?? .distantPast
            case ("LatitudeDegrees", "Position"): point?.latitude = Self.number(text)
            case ("LongitudeDegrees", "Position"): point?.longitude = Self.number(text)
            case ("AltitudeMeters", "Trackpoint"): point?.altitude = Self.number(text)
            case ("DistanceMeters", "Trackpoint"): point?.distance = Self.number(text)
            case ("Value", "HeartRateBpm"): point?.heartRate = Self.integer(text)
            case ("Cadence", "Trackpoint"): point?.cadence = Self.integer(text)
            case ("Speed", _): point?.speed = Self.number(text)
            case ("Watts", _): point?.power = Self.integer(text)
            default: break
            }
            return
        }
        switch (name, parent) {
        case ("Id", "Activity"): activityID = date(text)
        case ("Notes", "Activity"): content.notes = text
        case ("TotalTimeSeconds", "Lap"): if let value = Self.number(text) { lapTimes.append(value) }
        case ("DistanceMeters", "Lap"): if let value = Self.number(text) { lapDistances.append(value) }
        case ("Calories", "Lap"): if let value = Self.integer(text) { lapCalories.append(value) }
        default: break
        }
    }
}
