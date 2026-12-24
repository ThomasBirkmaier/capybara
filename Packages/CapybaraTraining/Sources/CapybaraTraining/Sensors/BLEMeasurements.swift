import Foundation

/// The Bluetooth GATT services and characteristics a ride uses (issue #449). All three devices
/// speak open standard profiles: the trainer the Fitness Machine Service, the power-meter pedals
/// the Cycling Power Service, the chest strap the Heart Rate Service. UUIDs as the 16-bit
/// assigned numbers CoreBluetooth accepts (`CBUUID(string:)`).
nonisolated public enum BLEProfile {
    public static let fitnessMachineService = "1826"
    public static let indoorBikeData = "2AD2"
    public static let fitnessMachineControlPoint = "2AD9"
    public static let fitnessMachineStatus = "2ADA"
    public static let supportedPowerRange = "2AD8"
    public static let supportedResistanceLevelRange = "2AD6"
    public static let cyclingPowerService = "1818"
    public static let cyclingPowerMeasurement = "2A63"
    public static let heartRateService = "180D"
    public static let heartRateMeasurement = "2A37"
    /// Issue #928: the strap, both pedals and a Di2 report their battery here.
    public static let batteryService = "180F"
    public static let batteryLevel = "2A19"
    /// Shimano's Bluetooth company identifier. A Di2 advertises no service at all, only maker
    /// data that begins with it.
    public static let shimanoCompanyID: UInt16 = 0x044A
}

/// Little-endian reads over a characteristic value; every read fails softly past the end.
nonisolated struct BLEByteReader {
    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var isAtEnd: Bool { offset >= bytes.count }

    mutating func uint8() -> UInt8? {
        guard offset + 1 <= bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func uint16() -> UInt16? {
        guard offset + 2 <= bytes.count else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func int16() -> Int16? {
        uint16().map { Int16(bitPattern: $0) }
    }

    mutating func skip(_ count: Int) -> Bool {
        guard offset + count <= bytes.count else { return false }
        offset += count
        return true
    }
}

/// Heart Rate Measurement (0x2A37): flags, then the rate as UInt8 or UInt16 (flag bit 0).
nonisolated public struct HeartRateMeasurement: Equatable, Sendable {
    public var beatsPerMinute: Int
    /// `false` only when the strap reports that it has no skin contact (flag bits 1–2 = 0b10).
    public var hasContact: Bool

    public init(beatsPerMinute: Int, hasContact: Bool = true) {
        self.beatsPerMinute = beatsPerMinute
        self.hasContact = hasContact
    }

    public static func parse(_ data: Data) -> HeartRateMeasurement? {
        var reader = BLEByteReader(data)
        guard let flags = reader.uint8() else { return nil }
        let rate: Int?
        if flags & 0x01 != 0 {
            rate = reader.uint16().map(Int.init)
        } else {
            rate = reader.uint8().map(Int.init)
        }
        guard let rate else { return nil }
        // Bit 2 = contact feature supported, bit 1 = contact detected.
        let contactSupported = flags & 0x04 != 0
        let contactDetected = flags & 0x02 != 0
        return HeartRateMeasurement(beatsPerMinute: rate, hasContact: !contactSupported || contactDetected)
    }
}

/// Cycling Power Measurement (0x2A63): flags (UInt16), instantaneous power (SInt16, W), then the
/// optional fields in flag order. Beyond the power it reads the pedal power balance (issue #495)
/// and the crank data, which carries the cadence as cumulative crank revolutions and the last
/// crank event time (1/1024 s).
nonisolated public struct CyclingPowerMeasurement: Equatable, Sendable {
    public var watts: Int
    public var crank: CrankRevolutions?
    /// Issue #495: the left leg's share of the power in percent (0–100), only from two-sided
    /// power meters such as Assioma Duo. The field gives the reference pedal's share in 0.5 %
    /// steps; flag bit 1 says the reference is the left pedal. An unknown reference is read as
    /// left too; a raw value above 100 % (e.g. 0xFF, "not available") is dropped.
    public var balanceLeft: Double?

    public init(watts: Int, crank: CrankRevolutions? = nil, balanceLeft: Double? = nil) {
        self.watts = watts
        self.crank = crank
        self.balanceLeft = balanceLeft
    }

    public static func parse(_ data: Data) -> CyclingPowerMeasurement? {
        var reader = BLEByteReader(data)
        guard let flags = reader.uint16(), let power = reader.int16() else { return nil }
        let watts = max(0, Int(power))
        // Bit 0: pedal power balance (UInt8). Bit 2: accumulated torque (UInt16).
        // Bit 4: wheel revolutions (UInt32 + UInt16). Bit 5: crank revolutions (UInt16 + UInt16).
        var balanceLeft: Double?
        if flags & 0x0001 != 0 {
            guard let raw = reader.uint8() else { return CyclingPowerMeasurement(watts: watts) }
            balanceLeft = raw <= 200 ? Double(raw) / 2 : nil
        }
        if flags & 0x0004 != 0, !reader.skip(2) {
            return CyclingPowerMeasurement(watts: watts, balanceLeft: balanceLeft)
        }
        if flags & 0x0010 != 0, !reader.skip(6) {
            return CyclingPowerMeasurement(watts: watts, balanceLeft: balanceLeft)
        }
        var crank: CrankRevolutions?
        if flags & 0x0020 != 0, let revolutions = reader.uint16(), let eventTime = reader.uint16() {
            crank = CrankRevolutions(cumulative: revolutions, lastEventTime: eventTime)
        }
        return CyclingPowerMeasurement(watts: watts, crank: crank, balanceLeft: balanceLeft)
    }
}

/// Cumulative crank revolutions and the time of the last crank event in 1/1024 s — both wrap.
nonisolated public struct CrankRevolutions: Equatable, Sendable {
    public var cumulative: UInt16
    public var lastEventTime: UInt16

    public init(cumulative: UInt16, lastEventTime: UInt16) {
        self.cumulative = cumulative
        self.lastEventTime = lastEventTime
    }
}

/// Indoor Bike Data (0x2AD2) of the Fitness Machine Service: flags (UInt16), then the fields the
/// flags announce, in this order. Bit 0 is inverted: instantaneous speed is present when it is 0.
nonisolated public struct IndoorBikeData: Equatable, Sendable {
    /// km/h, the trainer's virtual speed from the flywheel (issue #479); only in notifications
    /// whose "more data" bit is clear.
    public var speedKmh: Double?
    public var watts: Int?
    /// rpm. The KICKR only estimates it from the flywheel, so pedals take precedence.
    public var cadence: Double?
    public var heartRate: Int?

    public init(speedKmh: Double? = nil, watts: Int? = nil, cadence: Double? = nil, heartRate: Int? = nil) {
        self.speedKmh = speedKmh
        self.watts = watts
        self.cadence = cadence
        self.heartRate = heartRate
    }

    // One branch per flag of the FTMS Indoor Bike Data field table (in spec order) reads best
    // as written; splitting it would hide the field order the parser depends on.
    // swiftlint:disable:next cyclomatic_complexity
    public static func parse(_ data: Data) -> IndoorBikeData? {
        var reader = BLEByteReader(data)
        guard let flags = reader.uint16() else { return nil }
        var result = IndoorBikeData()
        func has(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        // Bit 0 = "more data"; speed (UInt16, 0.01 km/h) is present when it is NOT set.
        if !has(0) {
            guard let raw = reader.uint16() else { return result }
            result.speedKmh = Double(raw) / 100
        }
        if has(1), !reader.skip(2) { return result }                  // average speed
        if has(2) {                                                    // cadence, 0.5 rpm
            guard let raw = reader.uint16() else { return result }
            result.cadence = Double(raw) / 2
        }
        if has(3), !reader.skip(2) { return result }                  // average cadence
        if has(4), !reader.skip(3) { return result }                  // total distance (UInt24)
        if has(5), !reader.skip(2) { return result }                  // resistance level
        if has(6) {                                                    // instantaneous power
            guard let raw = reader.int16() else { return result }
            result.watts = max(0, Int(raw))
        }
        if has(7), !reader.skip(2) { return result }                  // average power
        if has(8), !reader.skip(5) { return result }                  // expended energy
        if has(9) {                                                    // heart rate
            guard let raw = reader.uint8() else { return result }
            result.heartRate = raw > 0 ? Int(raw) : nil
        }
        return result
    }
}

/// Cadence from consecutive crank readings (Cycling Power Service). Pedals report the same crank
/// event again until the next revolution, so a reading without a new event keeps the last
/// cadence — until such readings have come for `stopAfter` seconds, which means the rider
/// stopped pedaling.
///
/// Issue #1056: only time in which readings kept coming counts towards that stop. The Bluetooth
/// callbacks run on the main queue, so while the app is busy or in the background (a
/// screenshot, the switch to another app) the readings arrive late and bunched together; a
/// repeated event right after such a pause said nothing about the crank standing still, but it
/// used to read as 0 rpm, which pulled the shown 3-second mean down to about half for a moment.
nonisolated public struct CrankCadenceCalculator: Equatable, Sendable {
    /// Readings without a new crank event for this long read as 0 rpm.
    public static let stopAfter: TimeInterval = 3
    /// The most one pause between two readings adds to the time without a new event: a longer
    /// pause is a delay in delivery, not a crank standing still.
    public static let deliveryGap: TimeInterval = 1.5
    /// The crank event time (1/1024 s, UInt16) wraps after 64 s; across a pause about that long
    /// the pair of readings can't tell the time between them.
    static let wrapGap: TimeInterval = 60

    private var last: CrankRevolutions?
    /// When the previous reading came (any monotonic seconds).
    private var lastReadingAt: TimeInterval?
    /// Seconds of readings without a new crank event, each pause counted up to `deliveryGap`.
    private var quiet: TimeInterval = 0
    private var cadence: Double?

    public init() {}

    /// The cadence after a reading received at `now` (any monotonic seconds).
    public mutating func update(_ reading: CrankRevolutions, at now: TimeInterval) -> Double? {
        defer {
            last = reading
            lastReadingAt = now
        }
        guard let previous = last, let readAt = lastReadingAt else { return nil }
        let pause = max(now - readAt, 0)
        let revolutions = reading.cumulative &- previous.cumulative
        let ticks = reading.lastEventTime &- previous.lastEventTime
        if revolutions == 0 || ticks == 0 {
            quiet += min(pause, Self.deliveryGap)
            if quiet >= Self.stopAfter { cadence = 0 }
            return cadence
        }
        quiet = 0
        // After a pause the event time may have wrapped: this pair can't give a cadence.
        guard pause < Self.wrapGap else { return cadence }
        let seconds = Double(ticks) / 1024
        let rpm = Double(revolutions) / seconds * 60
        // A reading after a long gap (reconnect) spans many revolutions; drop implausible values.
        guard rpm.isFinite, rpm <= 250 else { return cadence }
        cadence = rpm
        return rpm
    }
}

/// Fitness Machine Status (0x2ADA, review R-5): the first byte says what changed on the trainer.
/// Only the two that take the trainer away from this app matter to the ride.
nonisolated public enum FitnessMachineStatus: Equatable, Sendable {
    /// 0x01: the trainer was reset (also after a power cut) and holds no target any more.
    case reset
    /// 0xFF: another client took control.
    case controlPermissionLost
    case other

    public static func parse(_ data: Data) -> FitnessMachineStatus? {
        guard let opCode = data.first else { return nil }
        switch opCode {
        case 0x01: return .reset
        case 0xFF: return .controlPermissionLost
        default: return .other
        }
    }
}

/// Supported Power Range (0x2AD8, review R-6): minimum and maximum power as sint16 watts, then
/// the increment (uint16). A range whose minimum isn't below its maximum is dropped.
nonisolated public enum SupportedPowerRange {
    public static func parse(_ data: Data) -> ClosedRange<Int>? {
        var reader = BLEByteReader(data)
        guard let minimum = reader.int16(), let maximum = reader.int16() else { return nil }
        let lower = max(0, Int(minimum))
        let upper = Int(maximum)
        guard lower < upper else { return nil }
        return lower...upper
    }
}
