import Foundation

/// Unpacks a gzip file (RFC 1952), as Strava's archive stores most activity files
/// (`1234.fit.gz`). Only the first member, which is all a single compressed file has.
nonisolated enum Gzip {

    /// Whether `data` starts with the gzip magic bytes.
    static func isGzip(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    /// The unpacked bytes; nil for anything that isn't a readable gzip file. Throws
    /// `Inflate.TooLarge` once it unpacks past `limit` (issue #892).
    static func decompress(_ data: Data, limit: Int) throws -> Data? {
        let bytes = [UInt8](data)
        // Magic, method 8 (deflate), flags, mtime (4), extra flags, OS.
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var offset = 10
        if flags & 0x04 != 0 {   // FEXTRA
            guard offset + 2 <= bytes.count else { return nil }
            offset += 2 + (Int(bytes[offset]) | Int(bytes[offset + 1]) << 8)
        }
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 {   // FNAME, FCOMMENT: zero-terminated
            while offset < bytes.count, bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 }   // FHCRC
        // The deflate stream, without the trailing CRC-32 and size.
        guard offset < bytes.count - 8 else { return nil }
        let stream = Data(bytes[offset..<(bytes.count - 8)])
        // Apple's `zlib` algorithm is raw DEFLATE (RFC 1951), exactly what gzip wraps.
        do {
            return try Inflate.data(stream, limit: limit)
        } catch let tooLarge as Inflate.TooLarge {
            throw tooLarge
        } catch {
            return nil
        }
    }
}
