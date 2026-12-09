import Foundation

// Garmin's Bluetooth protocol for the Edge (issue #799, D-5e8f9d): Multi-Link (several clients
// share one GATT connection, each service gets a one-byte handle) and GFDI (length, type,
// payload and Garmin's CRC-16, COBS-encoded between zero bytes). Garmin doesn't publish the
// protocol; what is known about it (service and message numbers, the order of the fields) comes
// from the Gadgetbridge project's description of it. This is an independent implementation in
// Swift, written for this app: no code was taken or translated from Gadgetbridge (AGPL-3.0) or
// from Garmin. Compared with Gadgetbridge's Garmin sources on 2026-12-07 and checked against
// an Edge 840 with firmware 30.21. The CRC table is the one Garmin's FIT documentation publishes.

/// The GATT side of Garmin's Multi-Link service.
nonisolated public enum GarminBLE {
    /// The Multi-Link service; an Edge connected by Garmin Connect is found by it.
    public static let multiLinkService = "6A4E2800-667B-11E3-949A-0800200C9A66"
    /// Notifications from the Edge.
    public static let receiveCharacteristic = "6A4E2810-667B-11E3-949A-0800200C9A66"
    /// Writes to the Edge.
    public static let sendCharacteristic = "6A4E2820-667B-11E3-949A-0800200C9A66"
    /// The 16-bit service an Edge advertises while it can be paired.
    public static let advertisedService = "FE1F"
    /// Garmin's Bluetooth company identifier, little-endian at the start of manufacturer data.
    public static let companyID: UInt16 = 0x0087
}

/// The GFDI message types the app sends or answers.
nonisolated public enum GFDIMessageType {
    public static let response: UInt16 = 5000
    public static let downloadRequest: UInt16 = 5002
    public static let uploadRequest: UInt16 = 5003
    public static let fileTransferData: UInt16 = 5004
    public static let createFile: UInt16 = 5005
    public static let setFileFlags: UInt16 = 5008
    public static let deviceInformation: UInt16 = 5024
    public static let systemEvent: UInt16 = 5030
    public static let configuration: UInt16 = 5050
    public static let currentTimeRequest: UInt16 = 5052

    /// A type with the high bit set carries a sequence number; its low byte counts from 5000.
    public static func normalized(_ raw: UInt16) -> UInt16 {
        raw & 0x8000 != 0 ? (raw & 0xFF) + 5000 : raw
    }
}

/// Little-endian writing.
nonisolated public struct GarminWriter {
    public private(set) var data = Data()

    public init() {}

    public mutating func u8(_ value: UInt8) { data.append(value) }
    public mutating func u16(_ value: UInt16) { append(value.littleEndian) }
    public mutating func u32(_ value: UInt32) { append(value.littleEndian) }
    public mutating func u64(_ value: UInt64) { append(value.littleEndian) }
    public mutating func bytes(_ value: Data) { data.append(value) }

    /// A string as Garmin writes it: one length byte, then UTF-8.
    public mutating func string(_ value: String) {
        let utf8 = Data(value.utf8.prefix(255))
        u8(UInt8(utf8.count))
        data.append(utf8)
    }

    private mutating func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }
}

/// Little-endian reading that yields 0 past the end, so a short message never traps.
nonisolated public struct GarminReader {
    private let bytes: [UInt8]
    public private(set) var offset = 0

    public init(_ data: Data) { bytes = [UInt8](data) }

    public var remaining: Int { max(0, bytes.count - offset) }

    public mutating func u8() -> UInt8 {
        guard offset < bytes.count else { offset += 1; return 0 }
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func u16() -> UInt16 { UInt16(u8()) | UInt16(u8()) << 8 }
    public mutating func u32() -> UInt32 { UInt32(u16()) | UInt32(u16()) << 16 }
    public mutating func u64() -> UInt64 { UInt64(u32()) | UInt64(u32()) << 32 }

    public mutating func string() -> String {
        let count = Int(u8())
        let start = min(offset, bytes.count)
        let end = min(start + count, bytes.count)
        offset += count
        return String(bytes: bytes[start..<end], encoding: .utf8) ?? ""
    }

    public mutating func rest() -> Data {
        let start = min(offset, bytes.count)
        offset = bytes.count
        return Data(bytes[start...])
    }
}

/// Garmin's CRC-16, the same one FIT files end with.
nonisolated public enum GarminCRC {
    private static let table: [UInt16] = [
        0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
        0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400
    ]

    public static func checksum(_ data: Data, seed: UInt16 = 0) -> UInt16 {
        var crc = seed
        for byte in data {
            for nibble in [byte & 0x0F, byte >> 4] {
                let carry = table[Int(crc & 0x0F)]
                crc = (crc >> 4) & 0x0FFF
                crc = crc ^ carry ^ table[Int(nibble)]
            }
        }
        return crc
    }

    /// Whether a whole FIT file ends with the CRC of everything before it.
    public static func isIntactFIT(_ data: Data) -> Bool {
        guard data.count > 14 else { return false }
        let body = data.prefix(data.count - 2)
        let stored = UInt16(data[data.endIndex - 2]) | UInt16(data[data.endIndex - 1]) << 8
        return checksum(body) == stored
    }
}

/// Consistent Overhead Byte Stuffing as Garmin uses it: a leading and a trailing zero byte.
nonisolated public enum GarminCOBS {
    public static func encode(_ data: Data) -> Data {
        var out = Data([0])
        var block = Data()
        for byte in data {
            if byte == 0 {
                out.append(UInt8(block.count + 1))
                out.append(block)
                block = Data()
            } else {
                block.append(byte)
                if block.count == 254 {
                    out.append(255)
                    out.append(block)
                    block = Data()
                }
            }
        }
        out.append(UInt8(block.count + 1))
        out.append(block)
        out.append(0)
        return out
    }

    /// Decodes the bytes between the zero bytes.
    public static func decode(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out = Data()
        var index = 0
        while index < bytes.count {
            let code = Int(bytes[index])
            index += 1
            if code == 0 { break }
            let end = min(index + code - 1, bytes.count)
            out.append(contentsOf: bytes[index..<end])
            index = end
            if code < 255, index < bytes.count { out.append(0) }
        }
        return out
    }
}

/// One GFDI message.
nonisolated public struct GFDIMessage: Equatable, Sendable {
    public var type: UInt16
    public var payload: Data

    public init(type: UInt16, payload: Data) {
        self.type = type
        self.payload = payload
    }

    /// Length (including itself and the CRC), type, payload, CRC-16.
    public var encoded: Data {
        var writer = GarminWriter()
        writer.u16(UInt16(payload.count + 6))
        writer.u16(type)
        writer.bytes(payload)
        writer.u16(GarminCRC.checksum(writer.data))
        return writer.data
    }

    /// A decoded frame, or nil when its length or CRC is wrong.
    public init?(frame: Data) {
        guard frame.count >= 6 else { return nil }
        var reader = GarminReader(frame)
        let length = Int(reader.u16())
        let rawType = reader.u16()
        guard length == frame.count else { return nil }
        let crcStart = frame.index(frame.endIndex, offsetBy: -2)
        let stored = UInt16(frame[crcStart]) | UInt16(frame[frame.index(after: crcStart)]) << 8
        guard GarminCRC.checksum(frame[frame.startIndex..<crcStart]) == stored else { return nil }
        type = GFDIMessageType.normalized(rawType)
        payload = Data(frame[frame.index(frame.startIndex, offsetBy: 4)..<crcStart])
    }

    /// The writes that carry the message on `handle`, each at most `maximumWrite` bytes long.
    public func writes(handle: UInt8, maximumWrite: Int) -> [Data] {
        let encoded = GarminCOBS.encode(self.encoded)
        let chunk = max(1, maximumWrite - 1)
        var writes: [Data] = []
        var start = encoded.startIndex
        while start < encoded.endIndex {
            let end = min(start + chunk, encoded.endIndex)
            writes.append(Data([handle]) + encoded[start..<end])
            start = end
        }
        return writes
    }
}

/// Puts GFDI frames back together from notifications that split or join them.
nonisolated public struct GFDIFrameAssembler {
    /// Review L10: the longest frame kept. Real GFDI messages are a few kilobytes; a stream that
    /// never ends its frame is dropped instead of filling the memory.
    public static let maxFrameBytes = 65_536

    private var buffer = Data()
    private var inFrame = false

    public init() {}

    /// The messages completed by `bytes` (a notification without its handle byte).
    public mutating func feed(_ bytes: Data) -> [GFDIMessage] {
        var messages: [GFDIMessage] = []
        for byte in bytes {
            if byte == 0 {
                if inFrame, !buffer.isEmpty {
                    if let message = GFDIMessage(frame: GarminCOBS.decode(buffer)) { messages.append(message) }
                    buffer = Data()
                    inFrame = false
                } else {
                    inFrame = true
                    buffer = Data()
                }
            } else if buffer.count < Self.maxFrameBytes {
                inFrame = true
                buffer.append(byte)
            } else {
                // Too long for any real frame: dropped, read again from the next frame start.
                inFrame = false
                buffer = Data()
            }
        }
        return messages
    }
}

/// Multi-Link control messages, sent and received on handle 0.
nonisolated public enum MultiLinkControl: Equatable, Sendable {
    case register(client: UInt64, service: UInt16)
    case registered(client: UInt64, service: UInt16, status: UInt8, handle: UInt8)
    case closeAll(client: UInt64)
    case closedAll(client: UInt64, status: UInt8)
    case other(type: UInt8, client: UInt64)

    public static let gfdiService: UInt16 = 1

    public var encoded: Data {
        var writer = GarminWriter()
        writer.u8(0)
        switch self {
        case let .register(client, service):
            writer.u8(0); writer.u64(client); writer.u16(service); writer.u8(0)
        case let .registered(client, service, status, handle):
            writer.u8(1); writer.u64(client); writer.u16(service); writer.u8(status); writer.u8(handle); writer.u8(0)
        case let .closeAll(client):
            writer.u8(5); writer.u64(client); writer.u16(0)
        case let .closedAll(client, status):
            writer.u8(6); writer.u64(client); writer.u16(0); writer.u8(status)
        case let .other(type, client):
            writer.u8(type); writer.u64(client)
        }
        return writer.data
    }

    /// A control message, given a notification on handle 0 without its handle byte.
    public init(_ data: Data) {
        var reader = GarminReader(data)
        let type = reader.u8()
        let client = reader.u64()
        let service = reader.u16()
        let status = reader.u8()
        switch type {
        case 0: self = .register(client: client, service: service)
        case 1: self = .registered(client: client, service: service, status: status, handle: reader.u8())
        case 5: self = .closeAll(client: client)
        case 6: self = .closedAll(client: client, status: status)
        default: self = .other(type: type, client: client)
        }
    }
}
