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
///
/// Issue #1116 (review F1, L2): the ride starts at its first point, oldest first whatever order
/// the file's tracks come in; the file's `<metadata><time>` is when it was written (an export
/// made a day later) and only stands in for a file without timed points.
nonisolated public enum GPXActivityParser {
    public static func parse(_ data: Data) throws -> ActivityFileContent {
        let delegate = GPXDelegate()
        try XMLActivityParsing.run(data, delegate: delegate, root: "gpx")
        var content = delegate.content
        content.points = content.points.enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map(\.element)
        content.start = content.points.first?.time ?? delegate.writtenAt
        return content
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
        if !delegate.lapCalories.isEmpty {
            // Summed as Double: crafted laps must not overflow (issue #891).
            content.calories = Int(clampingRounded: delegate.lapCalories.reduce(0.0) { $0 + Double($1) })
        }
        content.start = delegate.lapStartTimes.first ?? delegate.activityID ?? content.points.first?.time
        content.lapStarts = delegate.lapStartTimes
        return content
    }
}

nonisolated enum XMLActivityParsing {
    nonisolated enum ParseError: Error, Equatable {
        case notXML
        case wrongRoot
        /// The file declares a document type, which GPX and TCX never need (review L29).
        case documentType
    }

    /// Parses `data` with `delegate`. Leading whitespace is cut first: Strava's TCX files start
    /// with blanks before `<?xml`, which the parser refuses.
    static func run(_ data: Data, delegate: ElementCollector, root: String) throws {
        guard let first = data.firstIndex(of: UInt8(ascii: "<")) else { throw ParseError.notXML }
        guard !declaresDocumentType(data[first...]) else { throw ParseError.documentType }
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

    /// Review L29: whether anything but the XML declaration, processing instructions and comments
    /// comes before the root element in `<!…>` form, above all a `<!DOCTYPE`, where entities are
    /// declared. External entities are never loaded, as `XMLParser` resolves none by default; a
    /// file without a document type has no entities to blow up either, whatever the system's
    /// parser allows.
    static func declaresDocumentType(_ data: Data) -> Bool {
        // Review re-check (L29): a UTF-16 file spells `<!` with zero bytes between; its start is
        // read as UTF-8 first (the prologue lies there; a megabyte is far more than it needs).
        if let wide = utf16Encoding(of: data) {
            let start = data.prefix(1 << 20)
            let even = start.prefix(start.count - start.count % 2)
            guard let text = String(data: even, encoding: wide) else { return true }
            return declaresDocumentType(Data(text.utf8))
        }
        var index = data.startIndex
        while let open = data[index...].firstIndex(of: UInt8(ascii: "<")) {
            let rest = data[open...]
            let skipTo: Data
            if rest.starts(with: Data("<?".utf8)) {
                skipTo = Data("?>".utf8)
            } else if rest.starts(with: Data("<!--".utf8)) {
                skipTo = Data("-->".utf8)
            } else {
                // The root element, or a `<!DOCTYPE` or other declaration before it.
                return rest.starts(with: Data("<!".utf8))
            }
            guard let end = data.range(of: skipTo, in: data.index(after: open)..<data.endIndex) else { return false }
            index = end.upperBound
        }
        return false
    }

    /// The UTF-16 byte order `data` is written in, by its byte-order mark or a zero byte beside
    /// its first `<`; nil for UTF-8 and anything else.
    private static func utf16Encoding(of data: Data) -> String.Encoding? {
        let head = Array(data.prefix(2))
        guard head.count == 2 else { return nil }
        switch (head[0], head[1]) {
        case (0xFF, 0xFE): return .utf16
        case (0xFE, 0xFF): return .utf16
        case (UInt8(ascii: "<"), 0): return .utf16LittleEndian
        case (0, UInt8(ascii: "<")): return .utf16BigEndian
        default: return nil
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

    /// Review L29: the text kept of one element. Every value GPX and TCX hold is far shorter.
    static let textLimit = 64 * 1024

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        let room = Self.textLimit - text.utf8.count
        guard room > 0 else { return }
        guard string.utf8.count > room else {
            text += string
            return
        }
        // Cut at `room` bytes; a cut inside a character rounds down to the character before it.
        let end = string.utf8.index(string.utf8.startIndex, offsetBy: room)
        text += String(string[..<end])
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

    /// Keeps a finished point, up to `FileLimits.activityPoints` (issue #892); past that a crafted
    /// file is read on for its summary only.
    func keep(_ point: ActivityPoint) {
        if content.points.count < FileLimits.activityPoints { content.points.append(point) }
    }

    func end(_ name: String, parent: String, text: String) {}

    func date(_ text: String) -> Date? {
        if let date = withFraction.date(from: text) ?? withoutFraction.date(from: text) { return date }
        // Issue #1116 (review L1): a time without a zone is UTC, as GPX and TCX define it.
        guard Self.lacksZone(text) else { return nil }
        return withFraction.date(from: text + "Z") ?? withoutFraction.date(from: text + "Z")
    }

    /// Whether `text`, a date and time, names no zone: nothing after its time but digits, `:`
    /// and a fraction.
    static func lacksZone(_ text: String) -> Bool {
        guard let time = text.firstIndex(of: "T") else { return false }
        return text[text.index(after: time)...].allSatisfy { $0.isASCII && ($0.isNumber || $0 == ":" || $0 == ".") }
    }

    /// Issue #1116 (review L4): a device without a fix writes 0° 0°, a point in the Gulf of
    /// Guinea no ride passes; such a point keeps its time and values but no position.
    static func isNoFix(latitude: Double?, longitude: Double?) -> Bool {
        latitude == 0 && longitude == 0
    }

    /// Issue #891: a number beyond a trillion is no measurement; dropping it here keeps every
    /// whole-number conversion and lap sum below safe. `ActivityPlausibility` narrows each field
    /// further.
    static let largestNumber = 1e12

    static func number(_ text: String) -> Double? {
        guard let value = Double(text), value.isFinite, abs(value) <= largestNumber else { return nil }
        return value
    }

    static func integer(_ text: String) -> Int? {
        number(text).map { Int(clampingRounded: $0) }
    }
}

nonisolated final class GPXDelegate: ElementCollector {
    private var point: ActivityPoint?
    /// When the file was written (`<metadata><time>`).
    private(set) var writtenAt: Date?

    override func start(_ name: String, attributes: [String: String]) {
        guard name == "trkpt" || name == "rtept" else { return }
        var point = ActivityPoint(time: .distantPast)
        if let lat = attributes["lat"].flatMap(Self.number), let lon = attributes["lon"].flatMap(Self.number),
           !Self.isNoFix(latitude: lat, longitude: lon) {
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
                if let point, point.time != .distantPast { keep(point) }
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
        case ("time", "metadata"): writtenAt = writtenAt ?? date(text)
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
            if activities == 1, lapStartTimes.count < FileLimits.activityLaps,
               let start = attributes["StartTime"].flatMap({ self.date($0) }) {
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
                if var point, point.time != .distantPast {
                    if Self.isNoFix(latitude: point.latitude, longitude: point.longitude) {
                        point.latitude = nil
                        point.longitude = nil
                    }
                    keep(point)
                }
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
