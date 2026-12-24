import CryptoKit
import Foundation
import CapybaraTraining

/// Writing the export in format v2 (issue #507) into `Export/` (issue #625,
/// `InterchangeFolderLayout`): `capybara-context.json` on every run, `capybara-history.json` as
/// `InterchangeCompactExport.historyAction` decides (backgrounding, "Export now", a newly chosen folder), `README.txt` when missing or outdated, the Claude
/// Desktop extension in `Claude Desktop/` when the app carries a newer one (issue #620), and the v1
/// `capybara-export.json` removed once a history is in place. Every file is checked after
/// writing (issue #497). Issue #579: each coached athlete gets the same files in
/// `Athletes/<folder>/Export/`. Each run first moves a folder from before #625 into the layout.
nonisolated extension ClaudeExchangeFiles {

    /// One export run's input — `Sendable`, built on the main actor.
    struct ExportRequest: Sendable {
        var snapshot: InterchangeExport
        var generation: Int
        var mode: InterchangeCompactExport.ExportMode
        /// What the last successful run left in the folder.
        var lastHistory: InterchangeCompactExport.WrittenHistory?
        /// Issue #579: every coached athlete's export, written into `Athletes/<folder>/`.
        var athletes: [AthleteRequest] = []
        /// The athlete folders the last successful run left, by profile id: a renamed athlete's
        /// folder is moved along, a deleted athlete's export files are removed.
        var previousFolders: [UUID: String] = [:]
        /// The athletes the user deleted since the last successful run: their notebook goes too.
        var deletedAthletes: Set<UUID> = []
    }

    /// One coached athlete's share of an export run (issue #579).
    struct AthleteRequest: Sendable {
        var id: UUID
        var name: String
        /// The folder name below `Athletes/` (`InterchangeAthlete.folderNames`).
        var folder: String
        var snapshot: InterchangeExport
        var lastHistory: InterchangeCompactExport.WrittenHistory?
    }

    struct ExportResult: Sendable {
        var contextBytes: Int
        /// Set when this run wrote the history file.
        var writtenHistory: InterchangeCompactExport.WrittenHistory?
        var historyCurrent: Bool
        /// Issue #579: what this run left in each coached athlete's folder, by profile id.
        var athletes: [UUID: FilesResult] = [:]
        /// The athlete folders now in place, by profile id.
        var folders: [UUID: String] = [:]
        /// The request's `deletedAthletes`, dealt with.
        var handledDeletions: Set<UUID> = []

        /// Every history in the folder (own and coached) is current.
        var allHistoriesCurrent: Bool {
            historyCurrent && athletes.values.allSatisfy(\.historyCurrent)
        }
    }

    /// What one set of export files (own or a coached athlete's) ended as.
    struct FilesResult: Sendable {
        var contextBytes = 0
        var writtenHistory: InterchangeCompactExport.WrittenHistory?
        var historyCurrent = false
    }

    static func writeExport(_ request: ExportRequest, into folder: URL) throws -> ExportResult {
        guard folder.startAccessingSecurityScopedResource() else { throw FileError.folderAccessDenied }
        defer { folder.stopAccessingSecurityScopedResource() }
        // Issue #625: an old folder's files move into the layout first. Loose plans stay where
        // they are here: the plan scan moves those, so an open import never loses its file.
        tidyLegacyLayout(in: folder, includeLoosePlans: false)

        let own = try writeFiles(
            request.snapshot, generation: request.generation, mode: request.mode,
            lastHistory: request.lastHistory, in: folder
        )
        var result = ExportResult(
            contextBytes: own.contextBytes, writtenHistory: own.writtenHistory, historyCurrent: own.historyCurrent
        )
        // Best effort: neither may fail an export whose data files landed. The v1 file goes only
        // once a complete history is in the folder, so the full data never disappears for a while.
        writeReadmeIfNeeded(InterchangeCompactExport.readme, in: folder)
        if result.historyCurrent { removeLegacyExport(in: folder) }
        // Issue #620: the Claude Desktop extension and guide of this build, once per new build.
        copyClaudeExtensionIfNeeded(into: folder)

        // Issue #579: the coached athletes' folders, after the own files so those never wait.
        let athletesRoot = folder.appending(path: InterchangeAthlete.foldersDirectory, directoryHint: .isDirectory)
        moveRenamedFolders(request, in: athletesRoot)
        removeDeletedFolders(request, in: athletesRoot)
        result.handledDeletions = request.deletedAthletes
        for athlete in request.athletes {
            let directory = athletesRoot.appending(path: athlete.folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            result.athletes[athlete.id] = try writeFiles(
                athlete.snapshot, generation: request.generation, mode: request.mode,
                lastHistory: athlete.lastHistory, in: directory
            )
            result.folders[athlete.id] = athlete.folder
            writeReadmeIfNeeded(
                InterchangeCompactExport.readme(coachedAthlete: athlete.name, id: athlete.id), in: directory
            )
        }
        return result
    }

    /// The context file and, as `InterchangeCompactExport.historyAction` decides, the history
    /// file of one athlete in `directory/Export/`; both checked after writing.
    private static func writeFiles(
        _ snapshot: InterchangeExport, generation: Int, mode: InterchangeCompactExport.ExportMode,
        lastHistory: InterchangeCompactExport.WrittenHistory?, in directory: URL
    ) throws -> FilesResult {
        let history = InterchangeCompactExport.history(from: snapshot, generation: generation)
        let hash = digest(try InterchangeExportEncoder.encodeCompact(history.neutralized()))
        let exportDirectory = directory.appending(
            path: InterchangeFolderLayout.exportDirectory, directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let historyURL = exportDirectory.appending(path: InterchangeCompactExport.historyFileName)
        let action = InterchangeCompactExport.historyAction(
            mode: mode, contentHash: hash, lastWritten: lastHistory, bytesOnDisk: fileSize(of: historyURL)
        )
        var result = FilesResult(historyCurrent: action == .keep)
        var historyGeneration = lastHistory?.generation
        if action == .write {
            let data = try InterchangeExportEncoder.encodeCompact(history)
            try coordinatedWrite(data, to: historyURL)
            try verifySize(of: historyURL, expected: data.count)
            result.writtenHistory = .init(hash: hash, generation: generation, bytes: data.count)
            result.historyCurrent = true
            historyGeneration = generation
        }

        let context = InterchangeCompactExport.context(
            from: snapshot, generation: generation,
            historyGeneration: historyGeneration, historyCurrent: result.historyCurrent
        )
        let contextData = try InterchangeExportEncoder.encodeCompact(context)
        let contextURL = exportDirectory.appending(path: InterchangeCompactExport.contextFileName)
        try coordinatedWrite(contextData, to: contextURL)
        try verifySize(of: contextURL, expected: contextData.count)
        result.contextBytes = contextData.count
        return result
    }

    // MARK: - Coached athletes' folders (issue #579)

    /// A renamed athlete's folder moves along with its plans (`Plans/`). Best
    /// effort: when the move fails (or the new name is taken) the next write simply starts the
    /// new folder.
    private static func moveRenamedFolders(_ request: ExportRequest, in athletesRoot: URL) {
        let manager = FileManager.default
        for athlete in request.athletes {
            guard let previous = request.previousFolders[athlete.id], previous != athlete.folder,
                  previous.lowercased() != athlete.folder.lowercased() else { continue }
            let source = athletesRoot.appending(path: previous, directoryHint: .isDirectory)
            let target = athletesRoot.appending(path: athlete.folder, directoryHint: .isDirectory)
            guard manager.fileExists(atPath: source.path(percentEncoded: false)),
                  !manager.fileExists(atPath: target.path(percentEncoded: false)) else { continue }
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            coordinator.coordinate(
                writingItemAt: source, options: .forMoving,
                writingItemAt: target, options: .forReplacing,
                error: &coordinationError
            ) { from, to in
                guard (try? manager.moveItem(at: from, to: to)) != nil else { return }
                coordinator.item(at: from, didMoveTo: to)
            }
        }
    }

    /// A deleted athlete's export files go, so Claude no longer finds their data; the folder
    /// itself only when nothing else (its plans, or the notebook of an athlete who is only missing
    /// after a restore) is left in it. Best effort.
    private static func removeDeletedFolders(_ request: ExportRequest, in athletesRoot: URL) {
        let manager = FileManager.default
        let left = InterchangeAthlete.leftFolders(
            previous: request.previousFolders,
            current: Dictionary(request.athletes.map { ($0.id, $0.folder) }) { first, _ in first },
            deleted: request.deletedAthletes
        )
        for entry in left {
            let directory = athletesRoot.appending(path: entry.folder, directoryHint: .isDirectory)
            for name in [InterchangeCompactExport.contextFileName, InterchangeCompactExport.historyFileName] {
                removeFile(InterchangeFolderLayout.exportFile(name, in: directory))
            }
            removeFile(directory.appending(path: InterchangeCompactExport.readmeFileName))
            // Issue #662: the coach notebook holds their complaints; it goes with their data.
            let notes = InterchangeFolderLayout.coachNotesFile(in: directory)
            if entry.removesNotebook { removeFile(notes) }
            let coach = notes.deletingLastPathComponent()
            if let left = try? manager.contentsOfDirectory(atPath: coach.path(percentEncoded: false)),
               left.allSatisfy({ $0.hasPrefix(".") }) {
                removeFile(coach)
            }
            let export = directory.appending(path: InterchangeFolderLayout.exportDirectory, directoryHint: .isDirectory)
            if let left = try? manager.contentsOfDirectory(atPath: export.path(percentEncoded: false)),
               left.allSatisfy({ $0.hasPrefix(".") }) {
                removeFile(export)
            }
            if let left = try? manager.contentsOfDirectory(atPath: directory.path(percentEncoded: false)),
               left.allSatisfy({ $0.hasPrefix(".") }) {
                removeFile(directory)
            }
        }
    }

    /// The context file in the temporary directory for the share sheet ("Share…").
    static func writeShareFile(
        _ snapshot: InterchangeExport, generation: Int, historyGeneration: Int?
    ) throws -> URL {
        let context = InterchangeCompactExport.context(
            from: snapshot, generation: generation, historyGeneration: historyGeneration, historyCurrent: false
        )
        let url = FileManager.default.temporaryDirectory.appending(path: InterchangeCompactExport.contextFileName)
        try InterchangeExportEncoder.encodeCompact(context).write(to: url, options: .atomic)
        return url
    }

    // MARK: - Helpers

    /// Issue #497: the file is really in the folder with the size just written.
    private static func verifySize(of url: URL, expected: Int) throws {
        let size = fileSize(of: url)
        guard size == expected else {
            throw FileError.writeNotVerified(file: url.lastPathComponent, expected: expected, found: size)
        }
    }

    /// nil when the file doesn't exist (or can't be read).
    private static func fileSize(of url: URL) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return (attributes?[.size] as? NSNumber)?.intValue
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Issue #620: copies the Claude Desktop extension this build carries into `Claude Desktop/`
    /// unless the folder already holds it. Best effort; `folder` must already be accessible.
    private static func copyClaudeExtensionIfNeeded(into folder: URL) {
        guard let bundled = Bundle.main.url(
            forResource: InterchangeClaudeExtension.bundleFolderName, withExtension: nil
        ) else { return }
        _ = try? InterchangeClaudeExtension.copyIfNeeded(from: bundled, into: folder) { data, url in
            try coordinatedWrite(data, to: url)
        }
    }

    /// Issue #620: the same at launch and on returning to the foreground, so a freshly installed
    /// app drops its extension at the first start instead of waiting for the next export.
    static func deliverClaudeExtension(into folder: URL) {
        guard folder.startAccessingSecurityScopedResource() else { return }
        defer { folder.stopAccessingSecurityScopedResource() }
        copyClaudeExtensionIfNeeded(into: folder)
    }

    private static func writeReadmeIfNeeded(_ text: String, in folder: URL) {
        let url = folder.appending(path: InterchangeCompactExport.readmeFileName)
        let data = Data(text.utf8)
        if let existing = try? Data(contentsOf: url), existing == data { return }
        try? coordinatedWrite(data, to: url)
    }

    /// The v1 file would otherwise linger as a stale copy Claude might still read.
    private static func removeLegacyExport(in folder: URL) {
        removeFile(folder.appending(path: InterchangeCompactExport.legacyFileName))
    }

    /// Deletes `url` (a file or a folder), coordinated; nothing when it doesn't exist.
    private static func removeFile(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinationError) { target in
            try? FileManager.default.removeItem(at: target)
        }
    }
}
