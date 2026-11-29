import Foundation

/// A minimal FIT reader for the FIT export tests (issue #445): checks the header and both CRCs
/// and decodes normal-header definition/data records into plain field maps. Supports exactly
/// what `FitEncoder` writes (little endian, no compressed timestamps, no developer fields), so a
/// test can assert on what a real reader would see. Invalid markers are dropped, so a missing
/// value reads as an absent key.
nonisolated public enum FitTestDecoder {

    nonisolated public struct Message: Equatable, Sendable {
        public let global: UInt16
        /// Field number → raw unsigned value, invalid markers left out.
        public let fields: [UInt8: UInt64]
    }

    nonisolated public struct File: Equatable, Sendable {
        public let protocolVersion: UInt8
        public let profileVersion: UInt16
        public let messages: [Message]

        public func messages(_ global: UInt16) -> [Message] { messages.filter { $0.global == global } }
    }

    nonisolated public enum DecodeError: Error, Equatable {
        case tooShort
        case badSignature
        case headerCRCMismatch
        case dataSizeMismatch
        case fileCRCMismatch
        case undefinedLocalType(UInt8)
        case unsupportedRecord(UInt8)
        case truncated
    }

    nonisolated private struct FieldDefinition {
        let number: UInt8
        let size: UInt8
        let baseType: UInt8
    }

    nonisolated private struct Definition {
        let global: UInt16
        let fields: [FieldDefinition]
    }

    public static func decode(_ data: Data) throws -> File {
        let bytes = [UInt8](data)
        let headerSize = 14
        let end = try checkFrame(bytes)

        var definitions: [UInt8: Definition] = [:]
        var messages: [Message] = []
        var cursor = headerSize
        while cursor < end {
            let header = bytes[cursor]
            cursor += 1
            guard header & 0x80 == 0, header & 0x20 == 0 else { throw DecodeError.unsupportedRecord(header) }
            let local = header & 0x0F
            if header & 0x40 != 0 {
                definitions[local] = try readDefinition(bytes, at: &cursor, end: end)
            } else {
                guard let definition = definitions[local] else { throw DecodeError.undefinedLocalType(local) }
                messages.append(try readData(bytes, at: &cursor, end: end, definition: definition))
            }
        }
        return File(
            protocolVersion: bytes[1], profileVersion: UInt16(littleEndian: bytes, at: 2), messages: messages
        )
    }

    /// Checks the 14-byte header, its CRC, the data size and the file CRC; returns the index one
    /// past the last record byte.
    private static func checkFrame(_ bytes: [UInt8]) throws -> Int {
        guard bytes.count >= 16 else { throw DecodeError.tooShort }
        let headerSize = Int(bytes[0])
        guard headerSize == 14, bytes.count >= headerSize + 2 else { throw DecodeError.tooShort }
        guard Array(bytes[8..<12]) == Array(".FIT".utf8) else { throw DecodeError.badSignature }
        guard crc(Array(bytes[0..<12])) == UInt16(littleEndian: bytes, at: 12) else {
            throw DecodeError.headerCRCMismatch
        }
        let dataSize = Int(UInt32(littleEndian: bytes, at: 4))
        guard headerSize + dataSize + 2 == bytes.count else { throw DecodeError.dataSizeMismatch }
        let end = headerSize + dataSize
        guard crc(Array(bytes[0..<end])) == UInt16(littleEndian: bytes, at: end) else {
            throw DecodeError.fileCRCMismatch
        }
        return end
    }

    /// Reads a definition record's content (after its header byte) and advances `cursor`.
    private static func readDefinition(_ bytes: [UInt8], at cursor: inout Int, end: Int) throws -> Definition {
        guard cursor + 5 <= end else { throw DecodeError.truncated }
        let global = UInt16(littleEndian: bytes, at: cursor + 2)
        let count = Int(bytes[cursor + 4])
        cursor += 5
        guard cursor + count * 3 <= end else { throw DecodeError.truncated }
        let base = cursor
        let fields = (0..<count).map { index in
            FieldDefinition(
                number: bytes[base + index * 3], size: bytes[base + index * 3 + 1],
                baseType: bytes[base + index * 3 + 2]
            )
        }
        cursor += count * 3
        return Definition(global: global, fields: fields)
    }

    /// Reads a data record's content (after its header byte) and advances `cursor`. Invalid
    /// markers (all bits set) are dropped.
    private static func readData(
        _ bytes: [UInt8], at cursor: inout Int, end: Int, definition: Definition
    ) throws -> Message {
        var values: [UInt8: UInt64] = [:]
        for field in definition.fields {
            let size = Int(field.size)
            guard cursor + size <= end else { throw DecodeError.truncated }
            var raw: UInt64 = 0
            for offset in 0..<size {
                raw |= UInt64(bytes[cursor + offset]) << (8 * UInt64(offset))
            }
            cursor += size
            let invalid: UInt64 = size >= 8 ? .max : (UInt64(1) << (8 * UInt64(size))) - 1
            if raw != invalid { values[field.number] = raw }
        }
        return Message(global: definition.global, fields: values)
    }

    /// FIT's CRC-16, re-implemented independently of the encoder's copy.
    public static func crc(_ bytes: [UInt8]) -> UInt16 {
        let table: [UInt16] = [
            0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
            0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400
        ]
        var crc: UInt16 = 0
        for byte in bytes {
            for nibble in [byte & 0x0F, byte >> 4] {
                let tmp = table[Int(crc & 0x0F)]
                crc = (crc >> 4) & 0x0FFF
                crc ^= tmp ^ table[Int(nibble)]
            }
        }
        return crc
    }
}

private extension UInt16 {
    nonisolated init(littleEndian bytes: [UInt8], at index: Int) {
        self = UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
    }
}

private extension UInt32 {
    nonisolated init(littleEndian bytes: [UInt8], at index: Int) {
        self = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[index + $1]) << (8 * UInt32($1)) }
    }
}
