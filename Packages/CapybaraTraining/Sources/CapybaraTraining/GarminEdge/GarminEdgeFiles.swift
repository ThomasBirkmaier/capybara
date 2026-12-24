import Foundation

/// Garmin's clock starts on 31 December 1989, 00:00 UTC.
nonisolated public enum GarminTime {
    public static let epoch: TimeInterval = 631_065_600

    public static func date(_ seconds: UInt32) -> Date {
        Date(timeIntervalSince1970: TimeInterval(seconds) + epoch)
    }

    public static func seconds(_ date: Date) -> UInt32 {
        UInt32(clamping: Int64(date.timeIntervalSince1970 - epoch))
    }
}

/// One entry of the Edge's directory (file slot 0), 16 bytes each. The Edge lists only the files
/// no app has collected yet (SR-a0349d).
nonisolated public struct GarminDirectoryEntry: Equatable, Sendable {
    public var slot: UInt16
    public var dataType: UInt8
    public var subtype: UInt8
    public var size: UInt32
    public var date: Date

    public init(slot: UInt16, dataType: UInt8, subtype: UInt8, size: UInt32, date: Date) {
        self.slot = slot
        self.dataType = dataType
        self.subtype = subtype
        self.size = size
        self.date = date
    }

    /// FIT activity files are data type 128, subtype 4.
    public var isActivity: Bool { dataType == 128 && subtype == 4 }

    /// The entries of a directory file; the directory's own header entry (type 1) is left out.
    public static func entries(_ directory: Data) -> [GarminDirectoryEntry] {
        var reader = GarminReader(directory)
        var entries: [GarminDirectoryEntry] = []
        while reader.remaining >= 16 {
            let slot = reader.u16()
            let dataType = reader.u8()
            let subtype = reader.u8()
            _ = reader.u16() // file number
            _ = reader.u8() // specific flags
            _ = reader.u8() // file flags
            let size = reader.u32()
            let date = reader.u32()
            guard dataType != 1 else { continue }
            entries.append(GarminDirectoryEntry(
                slot: slot, dataType: dataType, subtype: subtype, size: size, date: GarminTime.date(date)
            ))
        }
        return entries
    }
}

/// What the first bytes of a FIT file say: its file type and when it was created.
nonisolated public struct FitFileHead: Equatable, Sendable {
    /// FIT `file_id.type`; 4 is an activity.
    public var fileType: Int
    public var created: Date?

    public init(fileType: Int, created: Date?) {
        self.fileType = fileType
        self.created = created
    }

    public var isActivity: Bool { fileType == 4 }

    /// How many bytes of a file are read to find its head: header, file_id definition and record.
    public static let readLength: UInt32 = 96

    /// The head of a FIT file from its first bytes, or nil when they hold no `file_id` message.
    public static func parse(_ data: Data) -> FitFileHead? {
        var scanner = FitHeadScanner(data)
        return scanner.fileID()
    }
}

/// Walks a FIT file's first records up to its `file_id` message (global message 0).
nonisolated private struct FitHeadScanner {
    private struct Definition {
        var global: UInt16
        var bigEndian: Bool
        var fields: [(number: UInt8, size: Int)]
    }

    private let bytes: [UInt8]
    private var position: Int
    private var definitions: [UInt8: Definition] = [:]

    init(_ data: Data) {
        bytes = [UInt8](data)
        position = bytes.count >= 12 ? Int(bytes[0]) : bytes.count
    }

    private var isFIT: Bool {
        bytes.count >= 12 && bytes[8...11].elementsEqual(Array(".FIT".utf8))
    }

    mutating func fileID() -> FitFileHead? {
        guard isFIT else { return nil }
        while position < bytes.count {
            let header = bytes[position]
            position += 1
            // A compressed timestamp header never comes before file_id.
            guard header & 0x80 == 0 else { return nil }
            if header & 0x40 != 0 {
                guard readDefinition(local: header & 0x0F, developerFields: header & 0x20 != 0) else { return nil }
                continue
            }
            guard let definition = definitions[header & 0x0F] else { return nil }
            guard let values = readValues(definition) else { return nil }
            guard definition.global == 0 else { continue }
            guard let type = values[0], type.count == 1 else { return nil }
            let created = values[4].flatMap { $0.count == 4 ? Self.uint32($0, bigEndian: definition.bigEndian) : nil }
            return FitFileHead(fileType: Int(type[0]), created: created.map(GarminTime.date))
        }
        return nil
    }

    private mutating func readDefinition(local: UInt8, developerFields: Bool) -> Bool {
        guard position + 5 <= bytes.count else { return false }
        let bigEndian = bytes[position + 1] == 1
        let global = Self.uint16(bytes[position + 2], bytes[position + 3], bigEndian: bigEndian)
        let count = Int(bytes[position + 4])
        position += 5
        guard position + count * 3 <= bytes.count else { return false }
        let fields = (0..<count).map { (number: bytes[position + $0 * 3], size: Int(bytes[position + $0 * 3 + 1])) }
        position += count * 3
        if developerFields {
            guard position < bytes.count else { return false }
            position += 1 + Int(bytes[position]) * 3
        }
        definitions[local] = Definition(global: global, bigEndian: bigEndian, fields: fields)
        return true
    }

    /// The field values of one data record by field number, or nil when the bytes end first.
    private mutating func readValues(_ definition: Definition) -> [UInt8: [UInt8]]? {
        var values: [UInt8: [UInt8]] = [:]
        for field in definition.fields {
            guard position + field.size <= bytes.count else { return nil }
            values[field.number] = Array(bytes[position..<position + field.size])
            position += field.size
        }
        return values
    }

    private static func uint16(_ first: UInt8, _ second: UInt8, bigEndian: Bool) -> UInt16 {
        bigEndian ? UInt16(first) << 8 | UInt16(second) : UInt16(first) | UInt16(second) << 8
    }

    private static func uint32(_ bytes: [UInt8], bigEndian: Bool) -> UInt32 {
        (bigEndian ? bytes : bytes.reversed()).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }
}

/// An activity file found on the Edge.
nonisolated public struct GarminEdgeFile: Equatable, Sendable, Identifiable {
    public var slot: UInt16
    public var size: UInt32
    public var start: Date

    public var id: UInt16 { slot }

    public init(slot: UInt16, size: UInt32, start: Date) {
        self.slot = slot
        self.size = size
        self.start = start
    }

    /// The name an import gives the file, in the preview and as the activity's source file.
    public var fileName: String { Self.fileName(slot: slot) }

    public static func fileName(slot: UInt16) -> String { "Garmin Edge #\(slot).fit" }

    /// Whether `name`, an imported activity's file name, is one an Edge import gave it.
    public static func isEdgeFileName(_ name: String) -> Bool {
        name.hasPrefix("Garmin Edge #") && name.hasSuffix(".fit")
    }
}

/// Which file slots a search reads, and in which order (SR-a0349d).
nonisolated public enum GarminEdgeSearchOrder {
    /// The search reads at least slots 1 to 400, and always `margin` slots beyond the highest
    /// one it ever found in use (SR-a0349d). The Edge reports no last slot: an empty slot and
    /// one far beyond its range answer alike. An Edge 840 with 162 activities filled gaps from
    /// below and used no slot above 297.
    public static let minimumSlots: UInt16 = 400
    public static let margin: UInt16 = 100

    /// The listed slots first, then the slots found empty at the last search, then the rest.
    /// Issue #1116 (review F3): a listed slot is read whatever its number, also beyond `highest`.
    public static func slots(
        listed: [UInt16], emptyLastTime: Set<UInt16>, highest: UInt16 = minimumSlots
    ) -> [UInt16] {
        var order: [UInt16] = []
        var seen: Set<UInt16> = []
        for slot in listed where slot >= 1 && seen.insert(slot).inserted { order.append(slot) }
        for slot in emptyLastTime.sorted() where slot >= 1 && slot <= highest && seen.insert(slot).inserted {
            order.append(slot)
        }
        for slot in UInt16(1)...max(1, highest) where seen.insert(slot).inserted { order.append(slot) }
        return order
    }
}

/// What the app remembers between searches: the slots that held no file last time, the
/// highest slot it ever found in use, and (issue #1116) the starts of files it needn't load again.
nonisolated public struct GarminEdgeSearchMemory: Codable, Equatable, Sendable {
    public static let storageKey = "garminEdgeSearchMemory"
    /// How many settled starts are kept, newest first; an Edge holds a few hundred activities.
    public static let settledLimit = 1_000

    public var emptySlots: Set<UInt16>
    public var highestUsedSlot: UInt16?
    /// Issue #1116 (review F4, F8): the starts of files already loaded and found to be a ride the
    /// app has (recorded side by side), and of imports deleted in the app. An Edge import loads
    /// none of them again; nil in a memory stored before.
    public var settledStartsStore: [Date]?

    public init(emptySlots: Set<UInt16> = [], highestUsedSlot: UInt16? = nil, settledStarts: [Date] = []) {
        self.emptySlots = emptySlots
        self.highestUsedSlot = highestUsedSlot
        self.settledStartsStore = settledStarts.isEmpty ? nil : settledStarts
    }

    enum CodingKeys: String, CodingKey {
        case emptySlots, highestUsedSlot
        case settledStartsStore = "settledStarts"
    }

    /// The settled starts, newest first.
    public var settledStarts: [Date] { settledStartsStore ?? [] }

    /// Remembers `start` as settled; the oldest go beyond `settledLimit`.
    public mutating func settle(_ starts: [Date]) {
        guard !starts.isEmpty else { return }
        let merged = Set(settledStarts + starts).sorted(by: >)
        settledStartsStore = Array(merged.prefix(Self.settledLimit))
    }

    /// The memory stored in `defaults`, or a fresh one.
    public static func stored(in defaults: UserDefaults = .standard) -> GarminEdgeSearchMemory {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    public func store(in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.storageKey)
    }
}

/// Which found files the import loads in full (SR-d6a856).
nonisolated public enum GarminEdgeSelection {
    /// How long before a known activity's start a file still counts as that activity.
    public static let leadTolerance: TimeInterval = 120

    /// The files whose start lies outside every known activity's window, from `leadTolerance`
    /// before its start to its end (or `leadTolerance` after its start when its length is
    /// unknown), oldest first.
    ///
    /// Issue #1116 (review F4, F8): nor a file whose start lies within `leadTolerance` of a
    /// `settled` one (`GarminEdgeSearchMemory.settledStarts`).
    public static func filesToLoad(
        _ files: [GarminEdgeFile], known: [KnownActivity], settled: [Date] = []
    ) -> [GarminEdgeFile] {
        files
            .filter { file in !known.contains { covers($0, file.start) } }
            .filter { file in !settled.contains { abs($0.timeIntervalSince(file.start)) <= leadTolerance } }
            .sorted { $0.start < $1.start }
    }

    /// Issue #1116: the files of `loaded` whose activity the preview of an import found to be in
    /// the app already (`imported` holds the file names it offers), to be remembered as settled.
    public static func settledFiles(
        _ loaded: [GarminEdgeFile], parsedNames: Set<String>, imported: Set<String>
    ) -> [GarminEdgeFile] {
        loaded.filter { parsedNames.contains($0.fileName) && !imported.contains($0.fileName) }
    }

    /// Issue #1116 (review F6): a strength session left open all day doesn't hide a ride, and a
    /// ride logged by hand has no real time to cover a file with; both are left to the preview's
    /// duplicate check after loading.
    static func covers(_ known: KnownActivity, _ start: Date) -> Bool {
        guard known.sport != .strength, !known.isHandLoggedRide else { return false }
        let from = known.start.addingTimeInterval(-leadTolerance)
        let to = known.start.addingTimeInterval(max(known.durationSeconds ?? 0, leadTolerance))
        return start >= from && start <= to
    }
}

/// Whether a Bluetooth device is a Garmin Edge (SR-d75f4c).
nonisolated public enum GarminEdgeRecognition {
    /// An Edge advertises Garmin's service FE1F or Garmin's company id, or another app (Garmin
    /// Connect) already holds a connection with the Multi-Link service.
    public static func isEdge(
        manufacturerData: Data?, advertisedServices: [String], connectedWithMultiLink: Bool
    ) -> Bool {
        if connectedWithMultiLink { return true }
        if advertisedServices.contains(where: { $0.uppercased() == GarminBLE.advertisedService }) { return true }
        guard let manufacturerData, manufacturerData.count >= 2 else { return false }
        let company = UInt16(manufacturerData[manufacturerData.startIndex])
            | UInt16(manufacturerData[manufacturerData.startIndex + 1]) << 8
        return company == GarminBLE.companyID
    }
}

/// The paired bike computer (SR-d75f4c): apart from the ride's sensors (`PairedSensors`), whose
/// roles feed live values; JSON in `@AppStorage(storageKey)`.
nonisolated public struct PairedBikeComputer: Codable, Equatable, Sendable {
    public static let storageKey = "pairedBikeComputer"

    /// `CBPeripheral.identifier`.
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    /// The stored pairing, or nil for none or unreadable JSON.
    public static func decode(_ json: String) -> PairedBikeComputer? {
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PairedBikeComputer.self, from: data)
    }

    public var json: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}
