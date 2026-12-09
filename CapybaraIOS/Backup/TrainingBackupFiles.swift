import Foundation
import CapybaraTraining

/// The backup's file work (issue #558), kept off the main actor like `ClaudeExchangeFiles`: every
/// function is `nonisolated`, synchronous and blocking (encoding, `NSFileCoordinator`, iCloud),
/// opens and closes the security scope of the folder it is handed itself, and only takes and
/// returns `Sendable` values.
nonisolated enum TrainingBackupFiles {

    /// One backup file: in the folder, or a copy kept in the app before a restore.
    nonisolated struct Entry: Equatable, Identifiable, Sendable {
        var name: String
        var date: Date
        var isSafetyCopy = false
        var id: String { (isSafetyCopy ? "local/" : "") + name }
    }

    /// What a write left behind.
    nonisolated struct WriteResult: Sendable {
        var name: String
        var deleted: [String]
        var entries: [Entry]
    }

    /// How many safety copies (taken before a restore) the app keeps.
    static let safetyCopyLimit = 5

    /// Writes `backup` as a new file and removes the old files `TrainingBackupPolicy` lets go —
    /// but only those among `ownFiles`, the ones this install wrote itself, so backups that were
    /// in the folder before (another iPhone, an earlier install) are never deleted. The steps are
    /// `TrainingBackupFolderWrite`'s (issue #899); this adds the scope and the coordinated files.
    static func write(_ backup: TrainingBackup, into folder: URL, ownFiles: Set<String>) throws -> WriteResult {
        let data = try backup.fileData()
        guard folder.startAccessingSecurityScopedResource() else {
            throw ClaudeExchangeFiles.FileError.folderAccessDenied
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        let written: TrainingBackupFolderWrite.Written
        do {
            written = try TrainingBackupFolderWrite.write(
                data, createdAt: backup.createdAt, into: folder, ownFiles: ownFiles, operations: folderOperations
            )
        } catch let error as TrainingBackupFolderWrite.NotVerified {
            throw ClaudeExchangeFiles.FileError.writeNotVerified(
                file: error.file, expected: error.expected, found: error.found
            )
        }
        return WriteResult(name: written.name, deleted: written.deleted, entries: entries(written.names))
    }

    /// The folder's files for `TrainingBackupFolderWrite`: coordinated writes and deletes, names
    /// with iCloud placeholders under their real name, and a size iCloud reports for a file it
    /// hasn't downloaded.
    private static let folderOperations = TrainingBackupFolderWrite.Operations(
        write: { try ClaudeExchangeFiles.coordinatedWrite($0, to: $1) },
        size: { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey])
            return values?.fileSize ?? values?.totalFileSize
        },
        names: { try TrainingBackupFiles.fileNames(in: $0) },
        delete: { try TrainingBackupFiles.coordinatedDelete($0) }
    )

    /// The backups in `folder`, newest first. A backup iCloud hasn't downloaded yet is listed as
    /// well (its download is requested), so it can be chosen for a restore.
    static func list(in folder: URL) throws -> [Entry] {
        guard folder.startAccessingSecurityScopedResource() else {
            throw ClaudeExchangeFiles.FileError.folderAccessDenied
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        return entries(try fileNames(in: folder))
    }

    /// Reads and decodes `entry`: from `folder` (coordinated, which also downloads it), or a
    /// safety copy from the app's own storage.
    static func read(_ entry: Entry, in folder: URL?) throws -> TrainingBackup {
        if entry.isSafetyCopy {
            return try TrainingBackup.decode(Data(contentsOf: try safetyDirectory().appending(path: entry.name)))
        }
        guard let folder else { throw ClaudeExchangeFiles.FileError.folderAccessDenied }
        let data = try ClaudeExchangeFiles.readPlan(
            folder.appending(path: entry.name), scope: folder, limit: FileLimits.backupBytes
        )
        return try TrainingBackup.decode(data)
    }

    // MARK: - Activity series (issue #592)

    /// The activities among `ids` whose series file is not yet in the folder's `Activities`
    /// subfolder (a file iCloud hasn't downloaded counts as there).
    static func missingActivitySeries(in folder: URL, ids: Set<UUID>) throws -> Set<UUID> {
        guard !ids.isEmpty else { return [] }
        guard folder.startAccessingSecurityScopedResource() else {
            throw ClaudeExchangeFiles.FileError.folderAccessDenied
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        return ids.subtracting(try activitySeriesIDs(in: folder))
    }

    /// Writes each series of `series` (by activity id) into the `Activities` subfolder; returns
    /// how many were written. Stops at the first file that fails, so the next backup retries the
    /// rest.
    @discardableResult
    static func writeActivitySeries(_ series: [UUID: Data], into folder: URL) throws -> Int {
        guard !series.isEmpty else { return 0 }
        guard folder.startAccessingSecurityScopedResource() else {
            throw ClaudeExchangeFiles.FileError.folderAccessDenied
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        let directory = folder.appending(path: TrainingBackupActivityFiles.folderName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written = 0
        for (id, data) in series {
            let name = TrainingBackupActivityFiles.fileName(for: id)
            let target = directory.appending(path: name)
            try ClaudeExchangeFiles.coordinatedWrite(data, to: target)
            try verifyWritten(target, name: name, expected: data.count)
            written += 1
        }
        return written
    }

    /// The series of the activities among `ids` found in the folder's `Activities` subfolder
    /// (coordinated reads, which also download from iCloud). Best effort: a file that is missing
    /// or can't be read is left out, and its activity is restored with its summary only.
    static func readActivitySeries(ids: Set<UUID>, in folder: URL) -> [UUID: Data] {
        guard !ids.isEmpty, folder.startAccessingSecurityScopedResource() else { return [:] }
        defer { folder.stopAccessingSecurityScopedResource() }
        let directory = folder.appending(path: TrainingBackupActivityFiles.folderName, directoryHint: .isDirectory)
        var series: [UUID: Data] = [:]
        for id in ids {
            let url = directory.appending(path: TrainingBackupActivityFiles.fileName(for: id))
            var coordinationError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
                // Issue #892: a series is a few megabytes at most; a larger file isn't one.
                if let data = try? FileLimits.read(readURL, limit: FileLimits.activityFileBytes) { series[id] = data }
            }
        }
        return series
    }

    /// Issue #637: the series of `ids` that can be found now, for a restore or for filling in
    /// the ones a restore missed: first from the folder's `Activities` subfolder (rewritten when
    /// a series changes, issue #593, so the newest), then from beside the safety copies (this
    /// iPhone) for the rest. Best effort, like `readActivitySeries`; nil `folder` reads the
    /// safety copies' only.
    static func readAvailableSeries(ids: Set<UUID>, folder: URL?) -> [UUID: Data] {
        guard !ids.isEmpty else { return [:] }
        var series = folder.map { readActivitySeries(ids: ids, in: $0) } ?? [:]
        let rest = ids.subtracting(series.keys)
        if !rest.isEmpty {
            series.merge(readSafetySeries(ids: rest)) { fromFolder, _ in fromFolder }
        }
        return series
    }

    /// The ids of the series files in `Activities` (placeholders under their real name); none
    /// while the subfolder doesn't exist.
    private static func activitySeriesIDs(in folder: URL) throws -> Set<UUID> {
        let directory = folder.appending(path: TrainingBackupActivityFiles.folderName, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        let placeholderSuffix = ".icloud"
        return Set(names.compactMap { name in
            let realName = name.hasPrefix(".") && name.hasSuffix(placeholderSuffix)
                ? String(name.dropFirst().dropLast(placeholderSuffix.count)) : name
            return TrainingBackupActivityFiles.activityID(fromFileName: realName)
        })
    }

    /// Keeps `backup` (the data just before a restore) in the app's own Application Support —
    /// never in the folder, so it never counts as one of the backups there. The newest
    /// `safetyCopyLimit` copies are kept.
    ///
    /// Issue #637: `series` (the store's activity series) goes beside the copies first, into
    /// `Before restore/Activities`, one file per activity shared by all copies, so a copy brings
    /// back every series even of rides the backup folder never got. Series no kept copy needs
    /// any more are removed with the old copies.
    static func writeSafetyCopy(_ backup: TrainingBackup, series: [UUID: Data]) throws {
        let directory = try safetyDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try writeSafetySeries(series)
        try backup.fileData().write(
            to: directory.appending(path: TrainingBackupPolicy.fileName(for: backup.createdAt)), options: .atomic
        )
        let dropped = try safetyCopies().dropFirst(safetyCopyLimit)
        for old in dropped {
            try? FileManager.default.removeItem(at: directory.appending(path: old.name))
        }
        // Only when a copy went: reading the kept copies costs a decode of each.
        if !dropped.isEmpty { pruneSafetySeries() }
    }

    /// Writes each series not already beside the safety copies with exactly these bytes (it
    /// changes when a second import adds the balance, issue #593).
    private static func writeSafetySeries(_ series: [UUID: Data]) throws {
        guard !series.isEmpty else { return }
        let directory = try safetySeriesDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (id, data) in series {
            let name = TrainingBackupActivityFiles.fileName(for: id)
            let target = directory.appending(path: name)
            // `FileManager`, not `URL.resourceValues`, which caches the size it read before. The
            // bytes are compared only when the size matches.
            if localFileSize(target) == data.count, (try? Data(contentsOf: target)) == data { continue }
            try data.write(to: target, options: .atomic)
            let written = localFileSize(target)
            guard written == data.count else {
                try? FileManager.default.removeItem(at: target)
                throw ClaudeExchangeFiles.FileError.writeNotVerified(file: name, expected: data.count, found: written)
            }
        }
    }

    private static func localFileSize(_ url: URL) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return (attributes?[.size] as? NSNumber)?.intValue
    }

    /// The series of `ids` beside the safety copies.
    private static func readSafetySeries(ids: Set<UUID>) -> [UUID: Data] {
        guard let directory = try? safetySeriesDirectory() else { return [:] }
        var series: [UUID: Data] = [:]
        for id in ids {
            let url = directory.appending(path: TrainingBackupActivityFiles.fileName(for: id))
            if let data = try? Data(contentsOf: url) { series[id] = data }
        }
        return series
    }

    /// Removes the series beside the safety copies that none of the kept copies names. Keeps
    /// everything when a copy can't be read, rather than guess.
    private static func pruneSafetySeries() {
        guard let directory = try? safetySeriesDirectory(),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)),
              let copies = try? safetyCopies()
        else { return }
        var needed = Set<UUID>()
        for copy in copies {
            guard let backup = try? read(copy, in: nil) else { return }
            needed.formUnion(backup.activityIDsWithSeries)
        }
        for name in names {
            guard let id = TrainingBackupActivityFiles.activityID(fromFileName: name), !needed.contains(id) else {
                continue
            }
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    /// The safety copies, newest first.
    static func safetyCopies() throws -> [Entry] {
        let directory = try safetyDirectory()
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return [] }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        return entries(names).map { entry in
            var entry = entry
            entry.isSafetyCopy = true
            return entry
        }
    }

    private static func safetyDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "Before restore", directoryHint: .isDirectory)
    }

    private static func safetySeriesDirectory() throws -> URL {
        try safetyDirectory().appending(path: TrainingBackupActivityFiles.folderName, directoryHint: .isDirectory)
    }

    // MARK: - Helpers

    /// The names in the folder, with an iCloud placeholder (`.<name>.icloud`) reported under its
    /// real name and its download requested.
    private static func fileNames(in folder: URL) throws -> [String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        let placeholderSuffix = ".icloud"
        return names.map { name in
            guard name.hasPrefix("."), name.hasSuffix(placeholderSuffix) else { return name }
            let realName = String(name.dropFirst().dropLast(placeholderSuffix.count))
            if TrainingBackupPolicy.date(fromFileName: realName) != nil {
                try? FileManager.default.startDownloadingUbiquitousItem(at: folder.appending(path: realName))
            }
            return realName
        }
    }

    private static func entries(_ names: [String]) -> [Entry] {
        Set(names)
            .compactMap { name in TrainingBackupPolicy.date(fromFileName: name).map { Entry(name: name, date: $0) } }
            .sorted { $0.date > $1.date }
    }

    /// Issue #637 (N8): checks the size of the file just written; one that doesn't match is
    /// removed again, so it never counts as written (the series sync skips files that exist).
    private static func verifyWritten(_ target: URL, name: String, expected: Int) throws {
        do {
            try TrainingBackupFolderWrite.verify(target, name: name, expected: expected, operations: folderOperations)
        } catch let error as TrainingBackupFolderWrite.NotVerified {
            throw ClaudeExchangeFiles.FileError.writeNotVerified(
                file: error.file, expected: error.expected, found: error.found
            )
        }
    }

    private static func coordinatedDelete(_ url: URL) throws {
        var coordinationError: NSError?
        var deleteError: (any Error)?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { url in
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                deleteError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let deleteError { throw deleteError }
    }
}
