import Foundation
import Compression

/// How much of a file the app reads at most (issue #892, review E3/E10). Every file the athlete
/// hands over or that lies in a chosen folder is read whole into memory, and compressed ones are
/// unpacked whole; without a ceiling a tiny crafted file could unpack to gigabytes, and one huge
/// plan left in the exchange folder would end the app at every launch. The limits lie far above
/// anything real: a week-long ride recorded every second is about 30 MB as GPX.
nonisolated public enum FileLimits {
    private static let megabyte = 1_048_576

    /// An activity file (FIT, GPX, TCX, gzipped or not), and what a gzipped one unpacks to.
    public static let activityFileBytes = 128 * megabyte
    /// Strava's `activities.csv`.
    public static let activityIndexBytes = 32 * megabyte
    /// A `.capyplan` file of any kind.
    public static let planBytes = 16 * megabyte
    /// The coach notebook.
    public static let coachNotesBytes = 4 * megabyte
    /// A backup file, and what a compressed one unpacks to.
    public static let backupBytes = 512 * megabyte

    /// Points and laps read from one activity: a week at one point per second, and far more laps
    /// than any device records.
    public static let activityPoints = 700_000
    public static let activityLaps = 10_000

    /// A file over its limit: refused with a message instead of read.
    nonisolated public struct TooLarge: LocalizedError, Equatable {
        public let fileName: String
        public let limit: Int

        public init(fileName: String, limit: Int) {
            self.fileName = fileName
            self.limit = limit
        }

        public var errorDescription: String? {
            String(localized: "\(fileName) is larger than \(limit / FileLimits.megabyte) MB and wasn't read.")
        }
    }

    /// The contents of `url`, refusing a file over `limit` bytes before reading it (the size is
    /// checked first, and the read stops one byte past the limit should the size be unknown or
    /// the file have grown meanwhile).
    public static func read(_ url: URL, limit: Int) throws -> Data {
        let tooLarge = TooLarge(fileName: url.lastPathComponent, limit: limit)
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit { throw tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw tooLarge }
        return data
    }
}

/// Raw DEFLATE (RFC 1951, what Apple's `zlib` algorithm reads) unpacked with a ceiling (issue
/// #892): `NSData.decompressed(using:)` unpacks everything before it returns, so a crafted file
/// of a few kilobytes could fill the memory. This stops as soon as the output passes `limit`.
nonisolated enum Inflate {

    /// Unpacked more than the limit allowed.
    nonisolated struct TooLarge: Error {}

    /// The unpacked bytes; throws `TooLarge` past `limit`, or the filter's error for anything
    /// that isn't a DEFLATE stream.
    static func data(_ compressed: Data, limit: Int) throws -> Data {
        let sink = Sink(limit: limit)
        let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
            try sink.take(chunk)
        }
        let chunkSize = 65_536
        var start = compressed.startIndex
        while start < compressed.endIndex {
            let end = min(start + chunkSize, compressed.endIndex)
            try filter.write(compressed[start..<end])
            start = end
        }
        try filter.finalize()
        return sink.data
    }

    /// Collects the filter's output up to the limit.
    nonisolated private final class Sink {
        private(set) var data = Data()
        private let limit: Int

        init(limit: Int) {
            self.limit = limit
        }

        func take(_ chunk: Data?) throws {
            guard let chunk else { return }
            guard data.count + chunk.count <= limit else { throw TooLarge() }
            data.append(chunk)
        }
    }
}
