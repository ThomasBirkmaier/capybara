import Foundation

/// The 1 Hz sensor recording of one ride (issue #449): power (W), cadence (rpm) and heart rate
/// (bpm) per second of ridden time — pauses are not recorded, so index `n` is the ride's elapsed
/// second `n`, the same clock the segments run on (`RideTimeline`). `nil` marks a second without
/// a value. It also counts which device delivered power and cadence, so the result can name its
/// source, and whether the trainer held an ERG target in each second (issue #450), for the
/// segments' `modeUsed`. Issue #479: the trainer's speed per second (0.01 km/h), for the
/// ride's distance. Issue #495: the pedals' left/right balance per second (left share, 0.1 %).
///
/// Persisted as a compact binary blob in `TrainingDay.rideSamplesData` (`encoded()`), written
/// during the ride too so an app kill keeps what was recorded.
nonisolated public struct RideSamples: Equatable, Sendable {
    /// Six hours; a ride never records beyond it.
    public static let maxSeconds = 6 * 3_600

    public private(set) var power: [Int?] = []
    public private(set) var cadence: [Int?] = []
    public private(set) var heartRate: [Int?] = []
    /// Per second: the trainer held a power target; nil where unknown (a gap, or a recording
    /// from before #450).
    public private(set) var erg: [Bool?] = []
    /// Per second: the trainer's speed in 0.01 km/h; nil where unknown (a gap, no trainer, or a
    /// recording from before #479).
    public private(set) var speed: [Int?] = []
    /// Per second: the left leg's share of the power in 0.1 % (0–1000) from two-sided power-meter
    /// pedals; nil where unknown (a gap, other devices, or a recording from before #495).
    public private(set) var balance: [Int?] = []
    /// Seconds whose power / cadence came from the pedals or the trainer.
    public private(set) var powerFromPedals = 0
    public private(set) var powerFromTrainer = 0
    public private(set) var cadenceFromPedals = 0
    public private(set) var cadenceFromTrainer = 0

    public init() {}

    public var count: Int { power.count }

    /// Whether any second carries a value — a ride without devices records nothing.
    public var hasValues: Bool {
        power.contains { $0 != nil } || cadence.contains { $0 != nil } || heartRate.contains { $0 != nil }
    }

    /// Records the values of elapsed second `second`. Seconds skipped since the last record
    /// become gaps; recording a second again replaces its values (sources count once).
    public mutating func record(
        second: Int, power: RideLiveReadings.Value?, cadence: RideLiveReadings.Value?,
        heartRate: RideLiveReadings.Value?, erg: Bool? = nil, speedKmh: Double? = nil,
        balanceLeft: Double? = nil
    ) {
        guard second >= 0, second < Self.maxSeconds else { return }
        let isNew = second >= count
        while count <= second {
            self.power.append(nil)
            self.cadence.append(nil)
            self.heartRate.append(nil)
            self.erg.append(nil)
            self.speed.append(nil)
            self.balance.append(nil)
        }
        self.power[second] = power.map { Self.rounded($0.value) }
        self.cadence[second] = cadence.map { Self.rounded($0.value) }
        self.heartRate[second] = heartRate.map { Self.rounded($0.value) }
        self.erg[second] = erg
        self.speed[second] = speedKmh.flatMap { $0.isFinite ? Self.rounded($0 * 100) : nil }
        self.balance[second] = balanceLeft.flatMap { $0.isFinite ? min(Self.rounded($0 * 10), 1_000) : nil }
        guard isNew else { return }
        switch power?.source {
        case .pedals: powerFromPedals += 1
        case .trainer: powerFromTrainer += 1
        case .strap, nil: break
        }
        switch cadence?.source {
        case .pedals: cadenceFromPedals += 1
        case .trainer: cadenceFromTrainer += 1
        case .strap, nil: break
        }
    }

    private static func rounded(_ value: Double) -> Int {
        Int(min(max(value, 0), Double(Self.gap - 1)).rounded())
    }

    /// The device that delivered most of the power seconds; nil without any.
    public var powerSource: RideSensorSource? {
        Self.majority(pedals: powerFromPedals, trainer: powerFromTrainer)
    }

    public var cadenceSource: RideSensorSource? {
        Self.majority(pedals: cadenceFromPedals, trainer: cadenceFromTrainer)
    }

    private static func majority(pedals: Int, trainer: Int) -> RideSensorSource? {
        if pedals == 0, trainer == 0 { return nil }
        return pedals >= trainer ? .pedals : .trainer
    }

    /// The first `seconds` seconds — the recording cut at the ride's end, e.g. when the last
    /// tick landed just past it.
    public func prefix(_ seconds: Int) -> RideSamples {
        guard seconds < count else { return self }
        var copy = self
        let end = max(0, seconds)
        copy.power = Array(power.prefix(end))
        copy.cadence = Array(cadence.prefix(end))
        copy.heartRate = Array(heartRate.prefix(end))
        copy.erg = Array(erg.prefix(end))
        copy.speed = Array(speed.prefix(end))
        copy.balance = Array(balance.prefix(end))
        return copy
    }

    /// The distance ridden in meters: the recorded speed summed over its seconds (1 Hz, so
    /// m/s per second is meters). Seconds without a speed add nothing; nil when no second has one.
    public var distanceMeters: Double? {
        let values = speed.compactMap { $0 }
        guard !values.isEmpty else { return nil }
        return Double(values.reduce(0, +)) / 100 / 3.6
    }

    /// Issue #627: an imported ride's series as a recording, so the history of a unit and the
    /// comparison of two rides measure it like a Capybara ride. Its wall clock becomes the
    /// recording's seconds (a pause stays a gap), cut at `maxSeconds`; speed turns from mm/s
    /// into 0.01 km/h. No ERG flag and no sources: the file doesn't say. Power, heart rate and
    /// balance get their short gaps filled as on the activity page (`ActivityAnalysis.filled`),
    /// so smart recording measures the same there and here.
    public init(activitySeries series: ActivitySeries) {
        let count = min(series.count, Self.maxSeconds)
        func cut(_ values: [Int?]) -> [Int?] {
            (0..<count).map { values.indices.contains($0) ? values[$0] : nil }
        }
        power = cut(ActivityAnalysis.filled(series.power))
        cadence = cut(series.cadence)
        heartRate = cut(ActivityAnalysis.filled(series.heartRate))
        erg = Array(repeating: nil, count: count)
        speed = cut(series.speed).map { mmPerSecond in
            mmPerSecond.map { Int((Double($0) * 0.36).rounded()) }
        }
        balance = cut(ActivityAnalysis.filled(series.balance))
    }

    // MARK: - Binary form

    private static let version: UInt8 = 4
    private static let gap: UInt16 = 0xFFFF
    private static let ergGap: UInt8 = 0xFF

    /// Version byte, the second count and the four source counters (UInt32 each), then power,
    /// cadence and heart rate as UInt16 per second, 0xFFFF for a gap — all little-endian — and
    /// (since version 2) the ERG flag as one byte per second: 1 ERG, 0 free, 0xFF unknown, and
    /// (since version 3) the speed as UInt16 per second in 0.01 km/h, 0xFFFF for a gap, and
    /// (since version 4) the left share as UInt16 per second in 0.1 %, 0xFFFF for a gap.
    public func encoded() -> Data {
        var data = Data(capacity: 21 + count * 11)
        data.append(Self.version)
        for value in [count, powerFromPedals, powerFromTrainer, cadenceFromPedals, cadenceFromTrainer] {
            Self.append(UInt32(clamping: value), to: &data)
        }
        for series in [power, cadence, heartRate] {
            for value in series {
                Self.append(value.map { UInt16(clamping: $0) } ?? Self.gap, to: &data)
            }
        }
        for value in erg {
            let byte: UInt8 = value.map { $0 ? 1 : 0 } ?? Self.ergGap
            data.append(byte)
        }
        for series in [speed, balance] {
            for value in series {
                Self.append(value.map { UInt16(clamping: $0) } ?? Self.gap, to: &data)
            }
        }
        return data
    }

    /// Decodes `encoded()` of version 1 to 4; nil for another version or a truncated blob.
    public init?(data: Data) {
        let bytes = [UInt8](data)
        guard let version = bytes.first, (1...Self.version).contains(version), bytes.count >= 21 else {
            return nil
        }
        func uint32(at offset: Int) -> Int {
            Int(UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24)
        }
        let count = uint32(at: 1)
        let perSecond = switch version {
        case 1: 6
        case 2: 7
        case 3: 9
        default: 11
        }
        guard count <= Self.maxSeconds, bytes.count >= 21 + count * perSecond else { return nil }
        powerFromPedals = uint32(at: 5)
        powerFromTrainer = uint32(at: 9)
        cadenceFromPedals = uint32(at: 13)
        cadenceFromTrainer = uint32(at: 17)
        func series(at start: Int) -> [Int?] {
            (0..<count).map { second in
                let offset = start + second * 2
                let raw = UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
                return raw == Self.gap ? nil : Int(raw)
            }
        }
        power = series(at: 21)
        cadence = series(at: 21 + count * 2)
        heartRate = series(at: 21 + count * 4)
        let ergStart = 21 + count * 6
        erg = (0..<count).map { second in
            guard version >= 2 else { return nil }
            switch bytes[ergStart + second] {
            case 0: return false
            case 1: return true
            default: return nil
            }
        }
        speed = version >= 3 ? series(at: 21 + count * 7) : Array(repeating: nil, count: count)
        balance = version >= 4 ? series(at: 21 + count * 9) : Array(repeating: nil, count: count)
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
