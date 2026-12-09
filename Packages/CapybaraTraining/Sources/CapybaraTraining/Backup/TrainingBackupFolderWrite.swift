import Foundation

/// Issue #899: writing a backup into the folder and pruning the old ones, in the package so the
/// steps are tested. The app hands in the file operations (coordinated, iCloud-aware); tests hand
/// in plain ones on a temporary folder. The security scope stays with the app.
nonisolated public enum TrainingBackupFolderWrite {

    /// The file work the steps need, on URLs inside the folder.
    nonisolated public struct Operations: Sendable {
        public var write: @Sendable (Data, URL) throws -> Void
        /// The file's size in bytes, nil when it can't be read.
        public var size: @Sendable (URL) -> Int?
        /// The names in the folder (a file iCloud hasn't downloaded under its real name).
        public var names: @Sendable (URL) throws -> [String]
        public var delete: @Sendable (URL) throws -> Void

        public init(
            write: @escaping @Sendable (Data, URL) throws -> Void,
            size: @escaping @Sendable (URL) -> Int?,
            names: @escaping @Sendable (URL) throws -> [String],
            delete: @escaping @Sendable (URL) throws -> Void
        ) {
            self.write = write
            self.size = size
            self.names = names
            self.delete = delete
        }
    }

    /// A file just written isn't there with the size written.
    nonisolated public struct NotVerified: Error, Equatable {
        public var file: String
        public var expected: Int
        public var found: Int?
    }

    /// What a write left behind.
    nonisolated public struct Written: Equatable, Sendable {
        public var name: String
        public var deleted: [String]
        /// The names in the folder afterwards.
        public var names: [String]
    }

    /// Writes `data` as the backup of `createdAt`, checks its size, and removes the old backups
    /// `TrainingBackupPolicy` lets go — only those among `ownFiles`, the ones this install wrote
    /// itself, so backups from another iPhone or an earlier install are never deleted.
    public static func write(
        _ data: Data, createdAt: Date, into folder: URL, ownFiles: Set<String>,
        calendar: Calendar = .current, operations: Operations
    ) throws -> Written {
        let name = TrainingBackupPolicy.fileName(for: createdAt)
        let target = folder.appending(path: name)
        try operations.write(data, target)
        try verify(target, name: name, expected: data.count, operations: operations)
        let names = try operations.names(folder)
        var sizes: [String: Int] = [:]
        for file in names where TrainingBackupPolicy.date(fromFileName: file) != nil {
            if let size = operations.size(folder.appending(path: file)) { sizes[file] = size }
        }
        var deleted: [String] = []
        for old in TrainingBackupPolicy.filesToDelete(names, sizes: sizes, now: createdAt, calendar: calendar)
        where old != name && ownFiles.contains(old) {
            // Best effort: a file that can't go now goes with a later backup.
            if (try? operations.delete(folder.appending(path: old))) != nil { deleted.append(old) }
        }
        return Written(name: name, deleted: deleted, names: try operations.names(folder))
    }

    /// Issue #637 (N8): checks the size of the file just written. A file that doesn't match is
    /// removed again, so it never counts as written (the series sync skips files that exist).
    public static func verify(_ target: URL, name: String, expected: Int, operations: Operations) throws {
        let found = operations.size(target)
        guard found != expected else { return }
        try? operations.delete(target)
        throw NotVerified(file: name, expected: expected, found: found)
    }
}
