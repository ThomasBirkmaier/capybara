import Foundation
import CapybaraTraining

/// The Claude exchange's file work (issues #441/#442), kept off the main actor: every function is
/// `nonisolated`, synchronous and blocking (JSON encoding, `NSFileCoordinator`, iCloud), meant to
/// run inside a `Task.detached` that `ClaudeExchangeController` awaits. Each one opens and closes
/// the security scope of the URL it was handed itself, so a caller never holds a scope across an
/// `await`. Only `Sendable` values go in and out.
nonisolated enum ClaudeExchangeFiles {

    nonisolated enum FileError: LocalizedError {
        case folderAccessDenied
        case fileAccessDenied
        /// An export file isn't in the folder with the size just written (issue #497).
        case writeNotVerified(file: String, expected: Int, found: Int?)

        var errorDescription: String? {
            switch self {
            case .folderAccessDenied: String(localized: "Access to the folder was denied.")
            case .fileAccessDenied: String(localized: "Access to the file was denied.")
            case .writeNotVerified(let file, let expected, let found):
                found.map { String(localized: "\(file) in the folder has \($0) bytes instead of \(expected).") }
                    ?? String(localized: "\(file) couldn't be found in the folder after writing.")
            }
        }
    }

    // MARK: - Folder layout (issue #625)

    /// Moves what's left of the layout before #625 into `InterchangeFolderLayout`, coordinated.
    /// `folder` must already be accessible. Best effort; leftovers are tried again next time.
    static func tidyLegacyLayout(in folder: URL, includeLoosePlans: Bool) {
        let operations = InterchangeFolderLayout.FileOperations(
            move: { try ClaudeExchangeFiles.coordinatedMove($0, to: $1) },
            remove: { try ClaudeExchangeFiles.coordinatedDelete($0) }
        )
        InterchangeFolderLayout.tidyLegacyLayout(
            in: folder, includeLoosePlans: includeLoosePlans, operations: operations
        )
    }

    // MARK: - Files

    /// The export itself (issue #507) is in `ClaudeExchangeFiles+Export.swift`.

    /// Writes `data` at `path` (relative to `folder`, e.g. `FIT/<name>.fit` for issue #445's FIT
    /// copy) — coordinated and atomic like the export; a missing subfolder is created.
    static func writeFile(_ data: Data, path: String, into folder: URL) throws {
        guard folder.startAccessingSecurityScopedResource() else { throw FileError.folderAccessDenied }
        defer { folder.stopAccessingSecurityScopedResource() }
        let target = folder.appending(path: path)
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try coordinatedWrite(data, to: target)
    }

    /// Issue #592: deletes the FIT copies in `FIT/` (issue #445) older than
    /// `FitCopyPolicy.keptDays`, coordinated. Other files there, and files iCloud hasn't
    /// downloaded, stay.
    static func pruneFitCopies(in folder: URL, now: Date) throws {
        guard folder.startAccessingSecurityScopedResource() else { throw FileError.folderAccessDenied }
        defer { folder.stopAccessingSecurityScopedResource() }
        let directory = folder.appending(path: InterchangeFolderLayout.fitDirectory, directoryHint: .isDirectory)
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
        )
        let files = urls.compactMap { url -> (name: String, modified: Date)? in
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate else { return nil }
            return (name: url.lastPathComponent, modified: modified)
        }
        for name in FitCopyPolicy.filesToDelete(files, now: now) {
            try? coordinatedDelete(directory.appending(path: name))
        }
    }

    // MARK: - Plan import

    /// The plan files (`*.capyplan`, `*.capyplan.json`) in each of `directories` (paths relative
    /// to `folder`, "" for the folder itself; issue #579 adds the coached athletes' folders), as
    /// paths relative to `folder`, sorted by name within each directory. Issue #625: plans lying
    /// loose in an athlete's folder (an older Claude extension saves them there) move into its
    /// `Plans/` first, so `directories` are the `Plans/` folders. A directory that doesn't
    /// exist yet has none. iCloud may list a not-yet-downloaded file as a `.<name>.icloud`
    /// placeholder: its download is requested and the next scan finds the real file.
    static func planFilePaths(in folder: URL, directories: [String]) throws -> [String] {
        guard folder.startAccessingSecurityScopedResource() else { throw FileError.folderAccessDenied }
        defer { folder.stopAccessingSecurityScopedResource() }
        // The folder itself must be readable; a `Plans/` folder may not exist yet.
        _ = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        tidyLegacyLayout(in: folder, includeLoosePlans: true)
        var paths: [String] = []
        for directory in directories {
            let url = directory.isEmpty ? folder : folder.appending(path: directory, directoryHint: .isDirectory)
            let names: [String]
            do {
                names = try FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))
            } catch {
                continue
            }
            let placeholderSuffix = ".icloud"
            for name in names where name.hasPrefix(".") && name.lowercased().hasSuffix(placeholderSuffix) {
                let realName = String(name.dropFirst().dropLast(placeholderSuffix.count))
                guard InterchangePlan.isPlanFileName(realName) else { continue }
                try? FileManager.default.startDownloadingUbiquitousItem(at: url.appending(path: realName))
            }
            paths += names
                .filter { InterchangePlan.isPlanFileName($0) }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { directory.isEmpty ? $0 : "\(directory)/\($0)" }
        }
        return paths
    }

    /// Reads `url` (coordinated, which also downloads an iCloud file) inside the security scope of
    /// `scope` — the exchange folder — or, when `nil`, of the file itself (a file opened in the app).
    /// A file over `limit` bytes is refused before it is read (`FileLimits`, issue #892).
    static func readPlan(_ url: URL, scope: URL?, limit: Int) throws -> Data {
        let scoped = scope ?? url
        let accessing = scoped.startAccessingSecurityScopedResource()
        defer { if accessing { scoped.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try FileLimits.read(readURL, limit: limit) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw FileError.fileAccessDenied }
        return try result.get()
    }

    /// A `.capyplan` file of any kind: `readPlan` with the plan's size limit.
    static func readPlanFile(_ url: URL, scope: URL?) throws -> Data {
        try readPlan(url, scope: scope, limit: FileLimits.planBytes)
    }

    /// Moves the plan file at `path` (relative to `folder`) into `<subfolder>/` next to it
    /// (created on demand) without ever overwriting an earlier file of the same name;
    /// `errorsReport` lands next to it as `<file>.errors.txt` for Claude to read.
    static func movePlan(at path: String, to subfolder: String, in folder: URL, errorsReport: String?) throws {
        guard folder.startAccessingSecurityScopedResource() else { throw FileError.folderAccessDenied }
        defer { folder.stopAccessingSecurityScopedResource() }
        let manager = FileManager.default
        let file = folder.appending(path: path)
        let name = file.lastPathComponent
        let directory = file.deletingLastPathComponent().appending(path: subfolder, directoryHint: .isDirectory)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var destination = directory.appending(path: name)
        if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
            destination = directory.appending(path: "\(Int(Date().timeIntervalSince1970))-\(name)")
        }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: (any Error)?
        coordinator.coordinate(
            writingItemAt: file, options: .forMoving,
            writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { source, target in
            do {
                try manager.moveItem(at: source, to: target)
                coordinator.item(at: source, didMoveTo: target)
            } catch {
                moveError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
        guard let errorsReport else { return }
        try coordinatedWrite(
            Data(errorsReport.utf8), to: directory.appending(path: destination.lastPathComponent + ".errors.txt")
        )
    }

    // MARK: - Shared

    /// Moves `source` to `target` (which must not exist), coordinated.
    static func coordinatedMove(_ source: URL, to target: URL) throws {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: (any Error)?
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving,
            writingItemAt: target, options: .forReplacing,
            error: &coordinationError
        ) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch {
                moveError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let moveError { throw moveError }
    }

    static func coordinatedDelete(_ url: URL) throws {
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

    static func coordinatedWrite(_ data: Data, to target: URL) throws {
        var coordinationError: NSError?
        var writeError: (any Error)?
        NSFileCoordinator().coordinate(
            writingItemAt: target, options: .forReplacing, error: &coordinationError
        ) { url in
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let writeError { throw writeError }
    }
}
