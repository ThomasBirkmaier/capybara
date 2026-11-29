import Foundation

/// Writes a `FitWorkout` as a FIT activity file (issue #445) — Garmin's binary format that Strava
/// and every training platform import. Pure: bytes in memory, no file I/O.
///
/// Layout (FIT protocol 2.0, little endian): a 14-byte header with its own CRC, the data records,
/// then a CRC over everything before it. Each record is either a *definition* (which global
/// message and which fields a local message type carries) or a *data* message for an already
/// defined local type. Messages are written in the order FIT readers expect for an activity:
/// `file_id`, timer start `event`, `record`s, `set`s, `lap`s, timer stop `event`, `session`,
/// `activity`.
///
/// Every message of one kind always carries the same fields, so each kind is defined once; a
/// missing value is written as the base type's "invalid" marker, which readers treat as absent.
nonisolated public enum FitEncoder {

    /// Seconds between the Unix epoch and the FIT epoch (1989-12-31 00:00:00 UTC).
    static let fitEpochOffset: TimeInterval = 631_065_600

    /// The FIT profile version written into the header (21.32).
    static let profileVersion: UInt16 = 2132

    /// The workout as a complete `.fit` file. `timeZone` only feeds the `activity` message's
    /// local timestamp (readers use it to show the local start time).
    public static func encode(_ workout: FitWorkout, timeZone: TimeZone = .current) -> Data {
        var writer = FitRecordWriter()
        let timerSeconds = workout.timerSeconds ?? workout.end.timeIntervalSince(workout.start)
        let laps = workout.laps.isEmpty
            ? [FitWorkout.Lap(start: workout.start, end: workout.end, timerSeconds: timerSeconds)]
            : workout.laps

        writer.write(fileID(created: workout.start))
        writer.write(timerEvent(at: workout.start, type: eventTypeStart))
        for sample in workout.samples.sorted(by: { $0.time < $1.time }) {
            writer.write(record(sample))
        }
        for (index, set) in workout.sets.enumerated() {
            writer.write(setMessage(set, index: index))
        }
        for (index, lap) in laps.enumerated() {
            writer.write(lapMessage(lap, index: index, isLast: index == laps.count - 1, workout: workout))
        }
        writer.write(timerEvent(at: workout.end, type: eventTypeStopAll))
        writer.write(session(workout, timerSeconds: timerSeconds, lapCount: laps.count))
        writer.write(activity(workout, timerSeconds: timerSeconds, timeZone: timeZone))

        return fileBytes(records: writer.bytes)
    }

    // MARK: - File framing

    /// Header + records + file CRC.
    static func fileBytes(records: [UInt8]) -> Data {
        var header: [UInt8] = [14, 0x20]
        header.appendLittleEndian(profileVersion)
        header.appendLittleEndian(UInt32(records.count))
        header.append(contentsOf: Array(".FIT".utf8))
        header.appendLittleEndian(crc(header))
        var file = header + records
        file.appendLittleEndian(crc(file))
        return Data(file)
    }

    /// FIT's CRC-16 (the profile's nibble-table variant), over `bytes`.
    static func crc(_ bytes: [UInt8]) -> UInt16 {
        let table: [UInt16] = [
            0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
            0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400
        ]
        var crc: UInt16 = 0
        for byte in bytes {
            var tmp = table[Int(crc & 0xF)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ table[Int(byte & 0xF)]
            tmp = table[Int(crc & 0xF)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ table[Int((byte >> 4) & 0xF)]
        }
        return crc
    }

    // MARK: - Value conversion

    /// A date as FIT `date_time` (seconds since the FIT epoch, UTC).
    static func fitTime(_ date: Date) -> UInt32 {
        let seconds = date.timeIntervalSince1970 - fitEpochOffset
        return UInt32(clamping: Int64(max(0, seconds).rounded(.down)))
    }

    /// Seconds as FIT's `uint32` scaled by 1000 (milliseconds).
    static func scaledSeconds(_ seconds: Double) -> UInt32 {
        UInt32(clamping: Int64((max(0, seconds) * 1000).rounded()))
    }

    /// An optional count/rate as uint8, nil (→ invalid) when absent or out of range.
    static func uint8(_ value: Int?) -> UInt8? {
        guard let value, value >= 0, value < 0xFF else { return nil }
        return UInt8(value)
    }

    /// Meters → the uint32 the distance fields hold (scale 100); nil when invalid.
    static func centimeters(_ meters: Double?) -> UInt32? {
        guard let meters, meters.isFinite, meters >= 0 else { return nil }
        let scaled = (meters * 100).rounded()
        return scaled < Double(UInt32.max) ? UInt32(scaled) : nil
    }

    /// m/s → the uint16 the speed fields hold (scale 1000); nil when invalid.
    static func millimetersPerSecond(_ speed: Double?) -> UInt16? {
        guard let speed, speed.isFinite, speed >= 0 else { return nil }
        let scaled = (speed * 1000).rounded()
        return scaled < Double(UInt16.max) ? UInt16(scaled) : nil
    }

    /// Issue #495: a left share in percent as the record's `left_right_balance` — the right
    /// pedal's whole percent with bit 7 set ("right"); nil when invalid.
    static func rightBalance(_ left: Double?) -> UInt8? {
        guard let left, left.isFinite, (0...100).contains(left) else { return nil }
        return UInt8((100 - left).rounded()) | 0x80
    }

    /// Issue #495: a left share in percent as a lap's or session's `left_right_balance_100` —
    /// the right pedal's share in 0.01 % with bit 15 set ("right"); nil when invalid.
    static func rightBalance100(_ left: Double?) -> UInt16? {
        guard let left, left.isFinite, (0...100).contains(left) else { return nil }
        return UInt16(((100 - left) * 100).rounded()) | 0x8000
    }

    /// An optional count/rate as uint16, nil (→ invalid) when absent or out of range.
    static func uint16(_ value: Int?) -> UInt16? {
        guard let value, value >= 0, value < 0xFFFF else { return nil }
        return UInt16(value)
    }

    // MARK: - Messages

    static let eventTimer: UInt8 = 0
    static let eventLap: UInt8 = 9
    static let eventSession: UInt8 = 8
    static let eventActivity: UInt8 = 26
    static let eventTypeStart: UInt8 = 0
    static let eventTypeStop: UInt8 = 1
    static let eventTypeStopAll: UInt8 = 4

    static func fileID(created: Date) -> FitMessage {
        FitMessage(global: 0, fields: [
            .init(0, .enumeration(4)),            // type: activity
            .init(1, .uint16(255)),               // manufacturer: development
            .init(2, .uint16(0)),                 // product
            .init(4, .uint32(fitTime(created)))   // time_created
        ])
    }

    static func timerEvent(at date: Date, type: UInt8) -> FitMessage {
        FitMessage(global: 21, fields: [
            .init(253, .uint32(fitTime(date))),   // timestamp
            .init(0, .enumeration(eventTimer)),   // event
            .init(1, .enumeration(type))          // event_type
        ])
    }

    static func record(_ sample: FitWorkout.Sample) -> FitMessage {
        FitMessage(global: 20, fields: [
            .init(253, .uint32(fitTime(sample.time))),
            .init(3, .uint8(uint8(sample.heartRate))),   // heart_rate, bpm
            .init(4, .uint8(uint8(sample.cadence))),     // cadence, rpm
            .init(5, .uint32(centimeters(sample.distance))),  // distance, m × 100
            .init(6, .uint16(millimetersPerSecond(sample.speed))), // speed, m/s × 1000
            .init(7, .uint16(uint16(sample.power))),     // power, W
            .init(30, .uint8(rightBalance(sample.balanceLeft))) // left_right_balance (issue #495)
        ])
    }

    static func setMessage(_ set: FitWorkout.WorkoutSet, index: Int) -> FitMessage {
        let weight = set.weightKg.flatMap { kg -> UInt16? in
            let scaled = (kg * 16).rounded()   // weight has scale 16
            return scaled > 0 && scaled < 0xFFFF ? UInt16(scaled) : nil
        }
        return FitMessage(global: 225, fields: [
            .init(254, .uint32(fitTime(set.end))),               // timestamp
            .init(0, .uint32(scaledSeconds(set.durationSeconds))), // duration
            .init(3, .uint16(uint16(set.repetitions))),          // repetitions
            .init(4, .uint16(weight)),                           // weight
            .init(5, .uint8(set.kind.rawValue)),                 // set_type
            .init(6, .uint32(fitTime(set.start))),               // start_time
            .init(7, .uint16(set.category?.rawValue)),           // category
            .init(8, .uint16(nil)),                              // category_subtype
            .init(9, .uint16(weight == nil ? nil : 1)),          // weight_display_unit: kilogram
            .init(10, .uint16(uint16(index)))                    // message_index
        ])
    }

    /// A lap's figures come from the samples in `start..<end` (the last lap includes its end), so
    /// laps laid end to end don't both count the sample on their shared boundary.
    static func lapMessage(_ lap: FitWorkout.Lap, index: Int, isLast: Bool, workout: FitWorkout) -> FitMessage {
        let stats = SampleStats(workout.samples.filter {
            $0.time >= lap.start && (isLast ? $0.time <= lap.end : $0.time < lap.end)
        })
        let timer = lap.timerSeconds ?? lap.end.timeIntervalSince(lap.start)
        return FitMessage(global: 19, fields: [
            .init(253, .uint32(fitTime(lap.end))),
            .init(254, .uint16(uint16(index))),                  // message_index
            .init(0, .enumeration(eventLap)),
            .init(1, .enumeration(eventTypeStop)),
            .init(2, .uint32(fitTime(lap.start))),               // start_time
            .init(7, .uint32(scaledSeconds(lap.end.timeIntervalSince(lap.start)))), // total_elapsed_time
            .init(8, .uint32(scaledSeconds(timer))),             // total_timer_time
            .init(9, .uint32(centimeters(stats.distance))),      // total_distance
            .init(13, .uint16(millimetersPerSecond(stats.avgSpeed))), // avg_speed
            .init(14, .uint16(millimetersPerSecond(stats.maxSpeed))), // max_speed
            .init(15, .uint8(stats.avgHeartRate)),
            .init(16, .uint8(stats.maxHeartRate)),
            .init(17, .uint8(stats.avgCadence)),
            .init(19, .uint16(stats.avgPower)),
            .init(20, .uint16(stats.maxPower)),
            .init(25, .enumeration(workout.activity.sport)),
            .init(34, .uint16(rightBalance100(stats.balanceLeft))), // left_right_balance (issue #495)
            .init(39, .enumeration(workout.activity.subSport))
        ])
    }

    static func session(_ workout: FitWorkout, timerSeconds: Double, lapCount: Int) -> FitMessage {
        let stats = SampleStats(workout.samples)
        return FitMessage(global: 18, fields: [
            .init(253, .uint32(fitTime(workout.end))),
            .init(254, .uint16(0)),                              // message_index
            .init(0, .enumeration(eventSession)),
            .init(1, .enumeration(eventTypeStop)),
            .init(2, .uint32(fitTime(workout.start))),           // start_time
            .init(5, .enumeration(workout.activity.sport)),
            .init(6, .enumeration(workout.activity.subSport)),
            .init(7, .uint32(scaledSeconds(workout.end.timeIntervalSince(workout.start)))),
            .init(8, .uint32(scaledSeconds(timerSeconds))),
            .init(9, .uint32(centimeters(stats.distance))),      // total_distance
            .init(11, .uint16(uint16(workout.calories))),        // total_calories, kcal
            .init(14, .uint16(millimetersPerSecond(stats.avgSpeed))), // avg_speed
            .init(15, .uint16(millimetersPerSecond(stats.maxSpeed))), // max_speed
            .init(16, .uint8(stats.avgHeartRate ?? uint8(workout.avgHeartRate))),
            .init(17, .uint8(stats.maxHeartRate)),
            .init(18, .uint8(stats.avgCadence)),
            .init(20, .uint16(stats.avgPower ?? uint16(workout.avgPower))),
            .init(21, .uint16(stats.maxPower)),
            .init(25, .uint16(0)),                               // first_lap_index
            .init(26, .uint16(uint16(lapCount))),                // num_laps
            .init(37, .uint16(rightBalance100(stats.balanceLeft))) // left_right_balance (issue #495)
        ])
    }

    static func activity(_ workout: FitWorkout, timerSeconds: Double, timeZone: TimeZone) -> FitMessage {
        let offset = TimeInterval(timeZone.secondsFromGMT(for: workout.end))
        return FitMessage(global: 34, fields: [
            .init(253, .uint32(fitTime(workout.end))),
            .init(0, .uint32(scaledSeconds(timerSeconds))),      // total_timer_time
            .init(1, .uint16(1)),                                // num_sessions
            .init(2, .enumeration(0)),                           // type: manual
            .init(3, .enumeration(eventActivity)),
            .init(4, .enumeration(eventTypeStop)),
            .init(5, .uint32(fitTime(workout.end.addingTimeInterval(offset)))) // local_timestamp
        ])
    }
}

/// Averages and maxima over a run of samples, nil where no sample carries the value.
nonisolated struct SampleStats {
    var avgHeartRate: UInt8?
    var maxHeartRate: UInt8?
    var avgCadence: UInt8?
    var avgPower: UInt16?
    var maxPower: UInt16?
    /// Meters: the sum of the samples' speeds (1 Hz) — issue #479. nil without any speed.
    var distance: Double?
    /// m/s over the samples with a speed.
    var avgSpeed: Double?
    var maxSpeed: Double?
    /// The left share in percent over the samples with power and a balance, weighted by power
    /// as the app does (`RideBalance`, issue #495).
    var balanceLeft: Double?

    init(_ samples: [FitWorkout.Sample]) {
        let heartRates = samples.compactMap(\.heartRate)
        // Pedaling seconds only, as the app averages cadence (`RideMetrics`): coasting isn't 0 rpm
        // of effort.
        let cadences = samples.compactMap(\.cadence).filter { $0 > 0 }
        let powers = samples.compactMap(\.power)
        avgHeartRate = FitEncoder.uint8(Self.mean(heartRates))
        maxHeartRate = FitEncoder.uint8(heartRates.max())
        avgCadence = FitEncoder.uint8(Self.mean(cadences))
        avgPower = FitEncoder.uint16(Self.mean(powers))
        maxPower = FitEncoder.uint16(powers.max())
        let speeds = samples.compactMap(\.speed)
        if !speeds.isEmpty {
            distance = speeds.reduce(0, +)
            avgSpeed = speeds.reduce(0, +) / Double(speeds.count)
            maxSpeed = speeds.max()
        }
        let balances = samples.compactMap { sample -> (power: Double, left: Double)? in
            guard let power = sample.power, power > 0, let left = sample.balanceLeft else { return nil }
            return (Double(power), left)
        }
        let work = balances.reduce(0) { $0 + $1.power }
        if work > 0 {
            balanceLeft = balances.reduce(0) { $0 + $1.power * $1.left } / work
        }
    }

    private static func mean(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }
}

// MARK: - Records

/// One FIT message: its global number and fields. Every message of the same global number the
/// encoder writes carries the same field list, so it shares one definition.
nonisolated struct FitMessage {
    nonisolated struct Field {
        let number: UInt8
        let value: FitValue

        init(_ number: UInt8, _ value: FitValue) {
            self.number = number
            self.value = value
        }
    }

    let global: UInt16
    let fields: [Field]
}

/// A field value of one FIT base type; nil writes that type's invalid marker.
nonisolated enum FitValue {
    case enumeration(UInt8?)
    case uint8(UInt8?)
    case uint16(UInt16?)
    case uint32(UInt32?)

    /// FIT base type byte.
    var baseType: UInt8 {
        switch self {
        case .enumeration: 0x00
        case .uint8: 0x02
        case .uint16: 0x84
        case .uint32: 0x86
        }
    }

    var size: UInt8 {
        switch self {
        case .enumeration, .uint8: 1
        case .uint16: 2
        case .uint32: 4
        }
    }

    func append(to bytes: inout [UInt8]) {
        switch self {
        case .enumeration(let value), .uint8(let value):
            bytes.append(value ?? 0xFF)
        case .uint16(let value):
            bytes.appendLittleEndian(value ?? 0xFFFF)
        case .uint32(let value):
            bytes.appendLittleEndian(value ?? 0xFFFF_FFFF)
        }
    }
}

/// Accumulates definition + data records, defining each global message once on its own local
/// message type (0…15; the encoder writes at most eight kinds).
nonisolated struct FitRecordWriter {
    private(set) var bytes: [UInt8] = []
    private var localTypes: [UInt16: UInt8] = [:]

    mutating func write(_ message: FitMessage) {
        let local: UInt8
        if let existing = localTypes[message.global] {
            local = existing
        } else {
            local = UInt8(localTypes.count)
            localTypes[message.global] = local
            writeDefinition(message, local: local)
        }
        bytes.append(local)   // normal header, data message
        for field in message.fields {
            field.value.append(to: &bytes)
        }
    }

    private mutating func writeDefinition(_ message: FitMessage, local: UInt8) {
        bytes.append(0x40 | local)   // normal header, definition message
        bytes.append(0)              // reserved
        bytes.append(0)              // architecture: little endian
        bytes.appendLittleEndian(message.global)
        bytes.append(UInt8(message.fields.count))
        for field in message.fields {
            bytes.append(field.number)
            bytes.append(field.value.size)
            bytes.append(field.value.baseType)
        }
    }
}

extension [UInt8] {
    nonisolated mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
