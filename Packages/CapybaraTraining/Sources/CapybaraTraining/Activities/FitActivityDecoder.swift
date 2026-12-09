import Foundation

/// Reads a FIT activity file from a bike computer, a watch, Zwift or Capybara itself (issue
/// #592), the counterpart to `FitEncoder`. Pure: bytes in, `ActivityFileContent` out.
///
/// Takes what real devices write: both header sizes (12 and 14 bytes), little- and big-endian
/// definitions, compressed timestamp headers, developer fields (skipped), arrays (first value),
/// several FIT files chained in one, and a file cut off mid-record (read up to the cut). CRCs
/// aren't checked: plenty of exporters write 0, and a damaged byte only spoils one value.
///
/// Read are `file_id` (a file that says it is a course or a workout is refused), `record` (time,
/// position, altitude, heart rate, cadence, distance, speed, power, left/right balance, the
/// enhanced fields preferred), `lap` (start times), `session` (the summary) and `sport`.
nonisolated public enum FitActivityDecoder {

    nonisolated public enum DecodeError: Error, Equatable {
        /// No FIT header at the start.
        case notFit
        /// A FIT file of another kind than an activity (a course, a workout, settings).
        case notAnActivity
    }

    /// Seconds between the Unix epoch and the FIT epoch (1989-12-31 00:00:00 UTC).
    static let fitEpochOffset: TimeInterval = 631_065_600
    /// FIT times below this are relative (seconds since the device powered on), not dates.
    static let firstAbsoluteTime: UInt32 = 0x1000_0000

    /// FIT's `left_right_balance` (issue #593): the low seven bits are a percent, the high bit
    /// says it is the right leg's. Without that bit the side is unknown, and it is read as the
    /// left leg's, as Capybara reads such a value from the pedals (`RideSamples`). nil above
    /// 100 %.
    static func leftShare(_ raw: Int) -> Double? {
        let percent = raw & 0x7F
        guard percent <= 100 else { return nil }
        return raw & 0x80 != 0 ? Double(100 - percent) : Double(percent)
    }

    public static func decode(_ data: Data) throws -> ActivityFileContent {
        let bytes = [UInt8](data)
        var reader = Reader()
        var offset = 0
        var files = 0
        while offset + 12 <= bytes.count {
            let headerSize = Int(bytes[offset])
            guard headerSize >= 12, offset + headerSize <= bytes.count,
                  Array(bytes[(offset + 8)..<(offset + 12)]) == Array(".FIT".utf8)
            else { break }
            let dataSize = Int(UInt32(bytes[offset + 4]) | UInt32(bytes[offset + 5]) << 8
                | UInt32(bytes[offset + 6]) << 16 | UInt32(bytes[offset + 7]) << 24)
            let start = offset + headerSize
            let end = min(start + dataSize, bytes.count)
            reader.readRecords(bytes, from: start, to: end)
            files += 1
            offset = start + dataSize + 2   // the file's CRC
        }
        guard files > 0 else { throw DecodeError.notFit }
        if let type = reader.fileType, type != 4 { throw DecodeError.notAnActivity }
        return reader.content()
    }

    static func date(_ fitTime: Int64) -> Date? {
        guard fitTime >= Int64(firstAbsoluteTime), fitTime < Int64(UInt32.max) else { return nil }
        return Date(timeIntervalSince1970: fitEpochOffset + TimeInterval(fitTime))
    }
}

// MARK: - Records

/// One field of a definition: where it sits in the data message and how to read it.
nonisolated private struct FitFieldSpec {
    let offset: Int
    let size: Int
    let baseType: UInt8
}

nonisolated private struct FitDefinition {
    let global: UInt16
    let bigEndian: Bool
    /// Field number → spec, the fields this reader can use only.
    let fields: [UInt8: FitFieldSpec]
    /// Bytes of one data message, developer fields included.
    let size: Int
}

/// One data message: reads a field's value off the file's bytes.
nonisolated private struct FitMessageView {
    let bytes: [UInt8]
    let base: Int
    let definition: FitDefinition

    /// The field's value as an integer (the first element of an array), nil when the field is
    /// missing, holds its base type's invalid marker, or isn't an integer type.
    func value(_ number: UInt8) -> Int64? { // swiftlint:disable:this cyclomatic_complexity
        // One case per FIT base type.
        guard let spec = definition.fields[number] else { return nil }
        let type = spec.baseType & 0x1F
        let width: Int
        switch type {
        case 0, 1, 2, 10, 13: width = 1
        case 3, 4, 11: width = 2
        case 5, 6, 12: width = 4
        default: return nil   // strings, floats, 64-bit
        }
        guard spec.size >= width else { return nil }
        var raw: UInt64 = 0
        for index in 0..<width {
            let byte = UInt64(bytes[base + spec.offset + index])
            raw = definition.bigEndian ? (raw << 8) | byte : raw | byte << (8 * UInt64(index))
        }
        switch type {
        case 0, 2, 13: return raw == 0xFF ? nil : Int64(raw)
        case 10, 11, 12: return raw == 0 ? nil : Int64(raw)
        case 1: return raw == 0x7F ? nil : Int64(Int8(bitPattern: UInt8(raw)))
        case 3: return raw == 0x7FFF ? nil : Int64(Int16(bitPattern: UInt16(raw)))
        case 4: return raw == 0xFFFF ? nil : Int64(raw)
        case 5: return raw == 0x7FFF_FFFF ? nil : Int64(Int32(bitPattern: UInt32(raw)))
        case 6: return raw == 0xFFFF_FFFF ? nil : Int64(raw)
        default: return nil
        }
    }

    func scaled(_ number: UInt8, scale: Double, offset: Double = 0) -> Double? {
        value(number).map { Double($0) / scale - offset }
    }

    func int(_ number: UInt8) -> Int? { value(number).map { Int($0) } }
}

/// Walks the records of one or more FIT files and collects what an activity needs.
nonisolated private struct Reader {
    /// The global messages read, and for each the fields wanted (all others are skipped; the
    /// timestamp, 253, is read in every message).
    static let wanted: [UInt16: Set<UInt8>] = [
        0: [0],                                                         // file_id: type
        12: [0, 1],                                                     // sport
        18: [2, 5, 6, 7, 8, 9, 11, 16, 17, 18, 20, 21, 22, 253],        // session
        19: [2, 253],                                                   // lap
        20: [0, 1, 2, 3, 4, 5, 6, 7, 30, 73, 78, 253]                   // record
    ]

    var fileType: Int64?
    var points: [ActivityPoint] = []
    var lapStarts: [Date] = []
    var sessions: [FitMessageSummary] = []
    var sport: (sport: Int?, subSport: Int?)?
    private var lastTimestamp: UInt32?

    mutating func readRecords(_ bytes: [UInt8], from start: Int, to end: Int) {
        var definitions = [FitDefinition?](repeating: nil, count: 16)
        var cursor = start
        while cursor < end {
            let header = bytes[cursor]
            cursor += 1
            if header & 0x80 != 0 {
                // Compressed timestamp header: local type in bits 5–6, a 5-bit time offset.
                guard let definition = definitions[Int((header >> 5) & 0x03)],
                      cursor + definition.size <= end else { return }
                let offset = UInt32(header & 0x1F)
                var timestamp: UInt32?
                if let last = lastTimestamp {
                    var time = (last & 0xFFFF_FFE0) | offset
                    if offset < last & 0x1F { time &+= 0x20 }
                    timestamp = time
                    lastTimestamp = time
                }
                handle(FitMessageView(bytes: bytes, base: cursor, definition: definition), timestamp: timestamp)
                cursor += definition.size
            } else if header & 0x40 != 0 {
                guard let parsed = Self.definition(bytes, at: cursor, end: end, developer: header & 0x20 != 0)
                else { return }
                definitions[Int(header & 0x0F)] = parsed.definition
                cursor += parsed.length
            } else {
                guard let definition = definitions[Int(header & 0x0F)],
                      cursor + definition.size <= end else { return }
                handle(FitMessageView(bytes: bytes, base: cursor, definition: definition), timestamp: nil)
                cursor += definition.size
            }
        }
    }

    /// A definition message at `cursor` (after its header byte) and its length in bytes; nil
    /// when it runs past `end`.
    private static func definition(
        _ bytes: [UInt8], at cursor: Int, end: Int, developer: Bool
    ) -> (definition: FitDefinition, length: Int)? {
        guard cursor + 5 <= end else { return nil }
        let bigEndian = bytes[cursor + 1] == 1
        let global = bigEndian
            ? UInt16(bytes[cursor + 2]) << 8 | UInt16(bytes[cursor + 3])
            : UInt16(bytes[cursor + 2]) | UInt16(bytes[cursor + 3]) << 8
        let fieldCount = Int(bytes[cursor + 4])
        var position = cursor + 5
        guard position + fieldCount * 3 <= end else { return nil }
        // Every message's timestamp, so compressed timestamps always count from the latest one.
        let wantedFields = (Self.wanted[global] ?? []).union([253])
        var fields: [UInt8: FitFieldSpec] = [:]
        var size = 0
        for index in 0..<fieldCount {
            let fieldStart = position + index * 3
            let number = bytes[fieldStart]
            let fieldSize = Int(bytes[fieldStart + 1])
            if wantedFields.contains(number) {
                fields[number] = FitFieldSpec(offset: size, size: fieldSize, baseType: bytes[fieldStart + 2])
            }
            size += fieldSize
        }
        position += fieldCount * 3
        if developer {
            guard position < end else { return nil }
            let developerCount = Int(bytes[position])
            position += 1
            guard position + developerCount * 3 <= end else { return nil }
            for index in 0..<developerCount {
                size += Int(bytes[position + index * 3 + 1])
            }
            position += developerCount * 3
        }
        return (FitDefinition(global: global, bigEndian: bigEndian, fields: fields, size: size), position - cursor)
    }

    private mutating func handle(_ message: FitMessageView, timestamp compressed: UInt32?) {
        // Issue #892: a definition without fields makes a one-byte message of every header byte,
        // so a crafted file could turn each byte into a point. It holds nothing to read anyway.
        guard message.definition.size > 0 else { return }
        var timestamp = compressed
        if let own = message.value(253) {
            timestamp = UInt32(clamping: own)
            lastTimestamp = timestamp
        }
        switch message.definition.global {
        case 0:
            fileType = fileType ?? message.value(0)
        case 12:
            if sport == nil { sport = (sport: message.int(0), subSport: message.int(1)) }
        case 18:
            addSession(message)
        case 19:
            addLap(message)
        case 20:
            addPoint(message, timestamp: timestamp)
        default:
            break
        }
    }

    // Issue #892: at most `FileLimits.activityLaps` sessions and laps and
    // `FileLimits.activityPoints` points, whatever the file holds.

    private mutating func addSession(_ message: FitMessageView) {
        guard sessions.count < FileLimits.activityLaps else { return }
        sessions.append(FitMessageSummary(message))
    }

    private mutating func addLap(_ message: FitMessageView) {
        guard lapStarts.count < FileLimits.activityLaps,
              let start = message.value(2).flatMap(FitActivityDecoder.date) else { return }
        lapStarts.append(start)
    }

    private mutating func addPoint(_ message: FitMessageView, timestamp: UInt32?) {
        guard points.count < FileLimits.activityPoints,
              let timestamp, let time = FitActivityDecoder.date(Int64(timestamp)) else { return }
        points.append(Self.point(message, time: time))
    }

    private static func point(_ message: FitMessageView, time: Date) -> ActivityPoint {
        let semicircle = 180 / 2_147_483_648.0
        var point = ActivityPoint(time: time)
        if let lat = message.value(0), let lon = message.value(1) {
            point.latitude = Double(lat) * semicircle
            point.longitude = Double(lon) * semicircle
        }
        point.altitude = message.scaled(78, scale: 5, offset: 500) ?? message.scaled(2, scale: 5, offset: 500)
        point.heartRate = message.int(3)
        point.cadence = message.int(4)
        point.distance = message.scaled(5, scale: 100)
        point.speed = message.scaled(73, scale: 1_000) ?? message.scaled(6, scale: 1_000)
        point.power = message.int(7)
        point.balanceLeft = message.int(30).flatMap(FitActivityDecoder.leftShare)
        return point
    }

    func content() -> ActivityFileContent {
        var content = ActivityFileContent()
        // A multisport file has a session per leg: the first one starts it, the figures add up.
        if let first = sessions.first {
            content.start = first.start
            content.fileSport = ActivitySport.fromFit(sport: first.sport, subSport: first.subSport)
            content.elapsedSeconds = Self.sum(sessions.map(\.elapsed))
            content.movingSeconds = Self.sum(sessions.map(\.timer))
            content.distanceMeters = Self.sum(sessions.map(\.distance))
            content.ascentMeters = Self.sum(sessions.map(\.ascent))
            content.calories = Self.sum(sessions.map { $0.calories.map(Double.init) }).map { Int($0) }
            if sessions.count == 1 {
                content.averagePower = first.avgPower
                content.maxPower = first.maxPower
                content.averageHeartRate = first.avgHeartRate
                content.maxHeartRate = first.maxHeartRate
                content.averageCadence = first.avgCadence
            }
        }
        if content.fileSport == nil, let sport {
            content.fileSport = ActivitySport.fromFit(sport: sport.sport, subSport: sport.subSport)
        }
        content.points = points.sorted { $0.time < $1.time }
        content.lapStarts = lapStarts.sorted()
        return content
    }

    private static func sum(_ values: [Double?]) -> Double? {
        let present = values.compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +)
    }
}

/// The fields of a FIT `session` message the import keeps.
nonisolated private struct FitMessageSummary {
    var start: Date?
    var sport: Int?
    var subSport: Int?
    var elapsed: Double?
    var timer: Double?
    var distance: Double?
    var ascent: Double?
    var calories: Int?
    var avgHeartRate: Int?
    var maxHeartRate: Int?
    var avgCadence: Int?
    var avgPower: Int?
    var maxPower: Int?

    init(_ message: FitMessageView) {
        start = message.value(2).flatMap(FitActivityDecoder.date)
        sport = message.int(5)
        subSport = message.int(6)
        elapsed = message.scaled(7, scale: 1_000)
        timer = message.scaled(8, scale: 1_000)
        distance = message.scaled(9, scale: 100)
        calories = message.int(11)
        avgHeartRate = message.int(16)
        maxHeartRate = message.int(17)
        avgCadence = message.int(18)
        avgPower = message.int(20)
        maxPower = message.int(21)
        ascent = message.int(22).map(Double.init)
    }
}
