import Foundation

/// One data point of an activity file (issue #592), in natural units, as the FIT, GPX and TCX
/// readers produce it. Missing values are nil.
nonisolated public struct ActivityPoint: Equatable, Sendable {
    public var time: Date
    /// Degrees (WGS 84).
    public var latitude: Double?
    public var longitude: Double?
    /// Meters above sea level.
    public var altitude: Double?
    /// Meters covered since the start.
    public var distance: Double?
    /// m/s.
    public var speed: Double?
    public var heartRate: Int?
    public var cadence: Int?
    public var power: Int?
    /// The left leg's share of the power in percent (issue #593: FIT's `left_right_balance`
    /// from two-sided power-meter pedals).
    public var balanceLeft: Double?

    public init(
        time: Date, latitude: Double? = nil, longitude: Double? = nil, altitude: Double? = nil,
        distance: Double? = nil, speed: Double? = nil, heartRate: Int? = nil, cadence: Int? = nil,
        power: Int? = nil, balanceLeft: Double? = nil
    ) {
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.distance = distance
        self.speed = speed
        self.heartRate = heartRate
        self.cadence = cadence
        self.power = power
        self.balanceLeft = balanceLeft
    }

    public var hasPosition: Bool { latitude != nil && longitude != nil }
}

/// The per-second series of an imported ride (issue #592), stored compressed in
/// `ExternalActivity.seriesData`. Index `n` is second `n` after the start on the wall clock, so
/// pauses and the seconds a device didn't record (smart recording) are gaps (nil). Values are
/// whole numbers in fixed units so the blob stays small: power W, heart rate bpm, cadence rpm,
/// speed mm/s, altitude and distance decimeters, position 1e-7 degrees, the left/right balance
/// as the left share in 0.1 % like `RideSamples.balance` (issue #593).
///
/// Unlike `RideSamples` (Capybara's own trainer recording, ridden time only) this follows the
/// clock, because outdoor files carry real pauses.
nonisolated public struct ActivitySeries: Equatable, Sendable {
    /// One day; anything recorded later is dropped.
    public static let maxSeconds = 24 * 3_600

    public internal(set) var power: [Int?] = []
    public internal(set) var heartRate: [Int?] = []
    public internal(set) var cadence: [Int?] = []
    /// mm/s.
    public internal(set) var speed: [Int?] = []
    /// Decimeters above sea level.
    public internal(set) var altitude: [Int?] = []
    /// Decimeters covered since the start.
    public internal(set) var distance: [Int?] = []
    /// 1e-7 degrees.
    public internal(set) var latitude: [Int?] = []
    public internal(set) var longitude: [Int?] = []
    /// The left leg's share of the power in 0.1 % (0–1000); nil where unknown, and everywhere
    /// in a series read before #593 (version 1).
    public internal(set) var balance: [Int?] = []
    /// The second each lap starts at, ascending; the first lap's 0 is left out. Empty for a
    /// single lap.
    public internal(set) var lapStarts: [Int] = []

    public init() {}

    /// The series of `points` relative to `start`: each point lands on its rounded second; a
    /// later point on the same second replaces the earlier one's values field by field, so a
    /// value it lacks keeps the earlier one's. Points before the start or past `maxSeconds` are
    /// dropped.
    public init(points: [ActivityPoint], start: Date, lapStarts: [Date] = []) {
        let indexed = points.compactMap { point -> (Int, ActivityPoint)? in
            let offset = point.time.timeIntervalSince(start)
            guard offset.isFinite else { return nil }
            let second = Int(offset.rounded())
            guard second >= 0, second < Self.maxSeconds else { return nil }
            return (second, point)
        }
        let count = (indexed.map(\.0).max() ?? -1) + 1
        let empty = [Int?](repeating: nil, count: count)
        power = empty
        heartRate = empty
        cadence = empty
        speed = empty
        altitude = empty
        distance = empty
        latitude = empty
        longitude = empty
        balance = empty
        // Two points on one second (a device writing faster than 1 Hz, or rounding) merge field
        // by field: an empty field never erases a value the earlier point brought.
        for (second, point) in indexed {
            power[second] = point.power.flatMap(Self.clamped) ?? power[second]
            heartRate[second] = point.heartRate.flatMap(Self.clamped) ?? heartRate[second]
            cadence[second] = point.cadence.flatMap(Self.clamped) ?? cadence[second]
            speed[second] = Self.scaled(point.speed, by: 1_000) ?? speed[second]
            altitude[second] = Self.scaled(point.altitude, by: 10) ?? altitude[second]
            distance[second] = Self.scaled(point.distance, by: 10) ?? distance[second]
            balance[second] = point.balanceLeft.flatMap { left in
                left.isFinite && left >= 0 && left <= 100 ? Int((left * 10).rounded()) : nil
            } ?? balance[second]
            if let latitude = point.latitude, let longitude = point.longitude,
               (-90...90).contains(latitude), (-180...180).contains(longitude),
               let scaledLatitude = Self.scaled(latitude, by: 10_000_000),
               let scaledLongitude = Self.scaled(longitude, by: 10_000_000) {
                // Latitude and longitude only as a pair, so a position is never half old, half new.
                self.latitude[second] = scaledLatitude
                self.longitude[second] = scaledLongitude
            }
        }
        self.lapStarts = Array(Set(lapStarts.compactMap { date -> Int? in
            let second = Int(date.timeIntervalSince(start).rounded())
            return second > 0 && second < count ? second : nil
        })).sorted()
    }

    public var count: Int { power.count }

    public var isEmpty: Bool { power.isEmpty }

    /// Whether any second carries a position: the ride can be drawn on a map.
    public var hasRoute: Bool { latitude.contains { $0 != nil } }

    /// Whether any second carries a left/right balance.
    public var hasBalance: Bool { balance.contains { $0 != nil } }

    /// Degrees at `second`; nil in a gap.
    public func coordinate(at second: Int) -> (latitude: Double, longitude: Double)? {
        guard latitude.indices.contains(second), let lat = latitude[second], let lon = longitude[second] else {
            return nil
        }
        return (Double(lat) / 10_000_000, Double(lon) / 10_000_000)
    }

    private static func scaled(_ value: Double?, by factor: Double) -> Int? {
        guard let value, value.isFinite else { return nil }
        let scaled = (value * factor).rounded()
        guard scaled > Double(Int32.min), scaled <= Double(Int32.max) else { return nil }
        return Int(scaled)
    }

    private static func clamped(_ value: Int) -> Int? {
        value >= 0 && value <= Int(Int32.max) ? value : nil
    }

    // MARK: - Binary form

    /// 2 since issue #593 (the balance column); 1 is still read.
    static let version: UInt8 = 2
    private static let gap = Int32.min

    /// The column order in the blob; altitude, distance and position are stored as differences
    /// to the previous value present, which compresses far better. Version 1 ends after the
    /// longitude.
    private var columns: [[Int?]] {
        [power, heartRate, cadence, speed, altitude, distance, latitude, longitude, balance]
    }

    private static func columnCount(version: UInt8) -> Int {
        version >= 2 ? 9 : 8
    }

    private static let deltaColumns: Set<Int> = [4, 5, 6, 7]
    /// Latitude and longitude (review L26): their difference is stored modulo 2³², so a ride across
    /// the 180th meridian (179.9° to −179.9°, a difference beyond Int32) reads back exactly. Every
    /// position fits an Int32, so the wrapped sum restores it; blobs written before stay the same.
    private static let wrappedColumns: Set<Int> = [6, 7]
    private static let balanceColumn = 8

    /// The version byte (2), then raw DEFLATE of: the second count and the lap count (UInt32
    /// each), the lap starts (UInt32 each), then nine columns of one Int32 per second (power,
    /// heart rate, cadence, speed, altitude, distance, latitude, longitude, balance),
    /// little-endian, Int32.min for a gap; altitude, distance and position as the difference to
    /// the previous present value (the first from 0). Version 1 had the first eight columns.
    /// Throws only when compression fails.
    public func encoded() throws -> Data {
        var payload = Data(capacity: 8 + lapStarts.count * 4 + count * 36)
        Self.append(UInt32(clamping: count), to: &payload)
        Self.append(UInt32(clamping: lapStarts.count), to: &payload)
        for lap in lapStarts { Self.append(UInt32(clamping: lap), to: &payload) }
        for (index, column) in columns.enumerated() {
            var previous = 0
            // A series built by hand may lack the balance column (the last); it is written as
            // gaps. Any other short column still yields a blob that doesn't decode.
            let values = index == Self.balanceColumn && column.count != count
                ? [Int?](repeating: nil, count: count) : column
            for value in values {
                guard let value else {
                    Self.append(Self.gap, to: &payload)
                    continue
                }
                Self.append(Self.stored(value, previous: previous, column: index), to: &payload)
                previous = value
            }
        }
        let compressed = try (payload as NSData).compressed(using: .zlib) as Data
        var data = Data([Self.version])
        data.append(compressed)
        return data
    }

    /// Decodes `encoded()`, version 1 or 2; nil for another version or a damaged blob, and for
    /// one that would unpack to more than the largest series can be (issue #892: a crafted file
    /// beside a backup mustn't fill the memory).
    public init?(data: Data) {
        guard let version = data.first, version >= 1, version <= Self.version else { return nil }
        let largest = 8 + Self.maxSeconds * 4 * (Self.columnCount(version: version) + 1)
        guard let payload = try? Inflate.data(data.dropFirst(), limit: largest) else { return nil }
        let bytes = [UInt8](payload)
        func uint32(at offset: Int) -> Int {
            Int(UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24)
        }
        guard bytes.count >= 8 else { return nil }
        let count = uint32(at: 0)
        let laps = uint32(at: 4)
        let columnCount = Self.columnCount(version: version)
        guard count <= Self.maxSeconds, laps <= count, bytes.count == 8 + laps * 4 + count * 4 * columnCount else {
            return nil
        }
        lapStarts = (0..<laps).map { uint32(at: 8 + $0 * 4) }
        var decoded: [[Int?]] = []
        var offset = 8 + laps * 4
        for index in 0..<columnCount {
            let delta = Self.deltaColumns.contains(index)
            var previous = 0
            var column = [Int?]()
            column.reserveCapacity(count)
            for _ in 0..<count {
                let raw = Int32(bitPattern: UInt32(uint32(at: offset)))
                offset += 4
                guard raw != Self.gap else {
                    column.append(nil)
                    continue
                }
                let value = delta ? Self.restored(raw, previous: previous, column: index) : Int(raw)
                column.append(value)
                previous = value
            }
            decoded.append(column)
        }
        power = decoded[0]
        heartRate = decoded[1]
        cadence = decoded[2]
        speed = decoded[3]
        altitude = decoded[4]
        distance = decoded[5]
        latitude = decoded[6]
        longitude = decoded[7]
        balance = columnCount > 8 ? decoded[8] : [Int?](repeating: nil, count: count)
    }

    /// One value as the blob holds it: itself, or for a difference column the difference to
    /// `previous`, wrapped for the position columns. Never the gap marker for a present value.
    private static func stored(_ value: Int, previous: Int, column: Int) -> Int32 {
        guard deltaColumns.contains(column) else { return Int32(clamping: value) }
        guard wrappedColumns.contains(column) else { return Int32(clamping: value - previous) }
        let wrapped = Int32(truncatingIfNeeded: value - previous)
        // A difference of exactly 2³¹ (214.75°) would read as a gap; a ten-millionth of a degree
        // off is a centimetre.
        return wrapped == gap ? gap + 1 : wrapped
    }

    /// The value a difference column's `raw` stands for after `previous`.
    private static func restored(_ raw: Int32, previous: Int, column: Int) -> Int {
        guard wrappedColumns.contains(column) else { return previous + Int(raw) }
        return Int(Int32(truncatingIfNeeded: previous &+ Int(raw)))
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
