import Foundation

// Issue #928: the batteries of the ride's devices. The heart-rate strap, both Assioma pedals and
// a Shimano Di2 all offer the standard Battery Service; the trainer runs on mains power. The app
// shows each level as a ring around the device's symbol and says once when one runs critically
// low. Nothing here leaves the phone.

/// The Battery Level characteristic: one byte, the level in percent.
nonisolated public enum BatteryLevel {
    /// The level in percent, nil for an empty value or one above 100.
    public static func parse(_ data: Data) -> Int? {
        guard let first = data.first, first <= 100 else { return nil }
        return Int(first)
    }
}

/// What a device's advertisement says beyond its services.
nonisolated public enum BLEAdvertisement {
    /// The company identifier that opens the maker data (low byte first), nil when it is shorter
    /// than two bytes.
    public static func companyID(_ manufacturerData: Data?) -> UInt16? {
        guard let manufacturerData, manufacturerData.count >= 2 else { return nil }
        let bytes = [UInt8](manufacturerData.prefix(2))
        return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
    }

    /// Whether the maker data marks a Shimano device — offered as electronic shifting.
    public static func isShimano(_ manufacturerData: Data?) -> Bool {
        companyID(manufacturerData) == BLEProfile.shimanoCompanyID
    }
}

/// How full a battery is, by the bands the ring is coloured in.
nonisolated public enum BatteryBand: Equatable, Sendable {
    case fine
    case low
    case critical

    /// Below this the band is low and the percentage shows beside the ring.
    public static let lowBelow = 25
    /// Below this the band is critical and a notification goes out once.
    public static let criticalBelow = 10

    public static func of(_ percent: Int) -> BatteryBand {
        if percent < criticalBelow { return .critical }
        if percent < lowBelow { return .low }
        return .fine
    }
}

/// One read of a battery.
nonisolated public struct BatteryReading: Codable, Equatable, Sendable {
    public var level: Int
    public var readAt: Date

    public init(level: Int, readAt: Date) {
        self.level = level
        self.readAt = readAt
    }
}

/// What a device's ring shows: one battery, or the left and right pedal.
nonisolated public struct DeviceBatteryDisplay: Equatable, Sendable {
    nonisolated public enum Side: Equatable, Sendable {
        case left
        case right
    }

    nonisolated public struct Cell: Equatable, Sendable {
        public var level: Int
        /// Which pedal, for a power meter with two; nil for a device with one battery.
        public var side: Side?
    }

    /// One cell, or left then right for pedals. Empty when nothing was read yet.
    public let cells: [Cell]
    /// The device isn't connected now: the ring shows the last levels as old.
    public let isStale: Bool
    /// When the oldest of the shown levels was read.
    public let readAt: Date?

    /// The display of a device's battery, or of a power meter's two pedals (`partner` is the
    /// second pedal's read).
    public init(main: BatteryReading?, partner: BatteryReading? = nil, isConnected: Bool) {
        if let partner {
            cells = [
                main.map { Cell(level: $0.level, side: .left) },
                Cell(level: partner.level, side: .right)
            ].compactMap { $0 }
        } else {
            cells = main.map { [Cell(level: $0.level, side: nil)] } ?? []
        }
        let reads = [main, partner].compactMap { $0 }
        readAt = reads.map(\.readAt).min()
        isStale = !isConnected && !reads.isEmpty
    }

    /// The weaker battery (the left pedal when both are even).
    public var weakest: Cell? {
        cells.min { $0.level < $1.level }
    }

    /// The band the ring is coloured in: the weaker battery's.
    public var band: BatteryBand? {
        weakest.map { BatteryBand.of($0.level) }
    }

    /// The battery whose percentage shows beside the ring: only below `BatteryBand.lowBelow`.
    public var shownPercent: Cell? {
        guard let weakest, weakest.level < BatteryBand.lowBelow else { return nil }
        return weakest
    }
}

/// A battery fell below `BatteryBand.criticalBelow`: one notification for this device.
nonisolated public struct BatteryAlert: Equatable, Sendable {
    public var deviceID: UUID
    public var level: Int
}

/// The last read of every device's battery and whether its critical level was already told
/// (JSON in `UserDefaults`, key `storageKey`). Values stay on this phone; they are not part of
/// the backup or any export.
nonisolated public struct BatteryLog: Codable, Equatable, Sendable {
    public static let storageKey = "deviceBatteries"
    /// A device told about is told again only after its battery was above this.
    public static let rearmAbove = 25

    nonisolated public struct Entry: Codable, Equatable, Sendable {
        public var reading: BatteryReading
        public var alerted: Bool
    }

    public private(set) var entries: [UUID: Entry] = [:]

    public init() {}

    public func reading(for id: UUID) -> BatteryReading? {
        entries[id]?.reading
    }

    /// Stores a read; returns the alert to post when the battery fell below the critical level
    /// and wasn't told since it was last above `rearmAbove`. A first read below it alerts too.
    public mutating func record(_ level: Int, for id: UUID, at date: Date) -> BatteryAlert? {
        var alerted = entries[id]?.alerted ?? false
        if level > Self.rearmAbove { alerted = false }
        var alert: BatteryAlert?
        if level < BatteryBand.criticalBelow, !alerted {
            alerted = true
            alert = BatteryAlert(deviceID: id, level: level)
        }
        entries[id] = Entry(reading: BatteryReading(level: level, readAt: date), alerted: alerted)
        return alert
    }

    public static func decode(_ raw: String) -> BatteryLog {
        guard !raw.isEmpty, let log = try? JSONDecoder().decode(BatteryLog.self, from: Data(raw.utf8))
        else { return BatteryLog() }
        return log
    }

    public func encoded() -> String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// When a battery that is only read on request (the pedals, the Di2) is read again.
nonisolated public struct BatteryReadSchedule: Sendable {
    /// Batteries drain slowly; every 10 minutes is plenty and costs the pedals little.
    public static let interval: TimeInterval = 600

    private var lastRead: [UUID: TimeInterval] = [:]

    public init() {}

    /// Due at once when never read, then `interval` after the last read. A clock that went back
    /// counts as due.
    public func isDue(_ id: UUID, at now: TimeInterval) -> Bool {
        guard let last = lastRead[id] else { return true }
        return now - last >= Self.interval || now < last
    }

    public mutating func didRead(_ id: UUID, at now: TimeInterval) {
        lastRead[id] = now
    }

    public mutating func reset() {
        lastRead = [:]
    }
}

/// A device a scan found, as far as finding the second pedal needs it.
nonisolated public struct PedalPartnerCandidate: Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var offersBattery: Bool

    public init(id: UUID, name: String, offersBattery: Bool) {
        self.id = id
        self.name = name
        self.offersBattery = offersBattery
    }
}

extension PairedSensors {
    /// The devices a scan found that can be the paired power meter's second pedal: Assioma pedals
    /// keep one Bluetooth link per pedal, and only the left one (`ASSIOMA…L`) measures power. The
    /// right one (`ASSIOMA…R`, another serial number) offers only its battery. A device paired
    /// for anything is never one.
    public func pedalPartnerCandidates(among found: [PedalPartnerCandidate]) -> [PedalPartnerCandidate] {
        guard let pedals = devices[.powerMeter], Self.isAssioma(pedals.name, side: "L") else { return [] }
        return found.filter { candidate in
            candidate.offersBattery && Self.isAssioma(candidate.name, side: "R")
                && role(of: candidate.id) == nil && shifting?.id != candidate.id
        }
    }

    /// The second pedal to pair on its own: the only candidate, nil when there is none or more.
    public func pedalPartner(among found: [PedalPartnerCandidate]) -> PedalPartnerCandidate? {
        let candidates = pedalPartnerCandidates(among: found)
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func isAssioma(_ name: String, side: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return name.hasPrefix("ASSIOMA") && name.hasSuffix(side) && name.count > "ASSIOMA".count + 1
    }
}
