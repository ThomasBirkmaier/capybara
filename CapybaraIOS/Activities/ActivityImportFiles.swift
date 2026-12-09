import Foundation
import CapybaraTraining

/// The file work of the activity import (issue #592), off the main actor like
/// `TrainingBackupFiles`: every function is `nonisolated`, synchronous and blocking (coordinated
/// reads, which also download from iCloud), and only takes and returns `Sendable` values.
nonisolated enum ActivityImportFiles {

    /// One activity file to read.
    nonisolated struct FileRef: Sendable {
        let url: URL
        /// Its path within the chosen folder (`activities/1234.fit.gz`), else its name.
        let path: String
        /// The folder whose security scope covers it; nil for a file picked on its own.
        let scope: URL?
    }

    /// The files found, and the Strava archive's `activities.csv` among them, if any.
    nonisolated struct Listing: Sendable {
        var files: [FileRef]
        var archive: StravaActivityIndex?
        /// A folder was read (not single files): only then is a missing `activities.csv` worth a
        /// hint (issue #622).
        var isFolder = false
    }

    /// What reading one file gave.
    nonisolated enum Outcome: Sendable {
        case parsed(ParsedActivity)
        case failed(ActivityImportFailure)
    }

    /// Every FIT, GPX and TCX file (also gzipped) in `folder` and its subfolders, and its
    /// `activities.csv`. An iCloud file not yet downloaded is listed under its real name; the
    /// coordinated read downloads it.
    static func list(folder: URL) throws -> Listing {
        guard folder.startAccessingSecurityScopedResource() else {
            throw ClaudeExchangeFiles.FileError.folderAccessDenied
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else {
            throw ClaudeExchangeFiles.FileError.folderAccessDenied
        }
        let rootDepth = folder.standardizedFileURL.pathComponents.count
        var files: [FileRef] = []
        var csv: URL?
        while let url = enumerator.nextObject() as? URL {
            var name = url.lastPathComponent
            let placeholderSuffix = ".icloud"
            if name.hasPrefix("."), name.hasSuffix(placeholderSuffix) {
                name = String(name.dropFirst().dropLast(placeholderSuffix.count))
            } else if name.hasPrefix(".") {
                continue
            }
            let real = url.deletingLastPathComponent().appending(path: name)
            if name.lowercased() == "activities.csv" {
                csv = csv ?? real
            } else if ActivityFileReader.format(ofFileNamed: name) != nil {
                let components = real.standardizedFileURL.pathComponents.dropFirst(rootDepth)
                let path = components.isEmpty ? name : components.joined(separator: "/")
                files.append(FileRef(url: real, path: path, scope: folder))
            }
        }
        let archive = csv
            .flatMap { try? ClaudeExchangeFiles.readPlan($0, scope: folder, limit: FileLimits.activityIndexBytes) }
            .flatMap { String(bytes: $0, encoding: .utf8) }
            .map { StravaActivityIndex(csv: $0) }
        return Listing(files: files.sorted { $0.path < $1.path }, archive: archive, isFolder: true)
    }

    /// Single files (picked in Files, or handed over by another app); anything that isn't an
    /// activity file is left out.
    static func list(files urls: [URL]) -> Listing {
        Listing(
            files: urls
                .filter { ActivityFileReader.format(ofFileNamed: $0.lastPathComponent) != nil }
                .map { FileRef(url: $0, path: $0.lastPathComponent, scope: nil) },
            archive: nil
        )
    }

    static func read(_ file: FileRef, archive: StravaActivityIndex?) -> Outcome {
        // Review L27: a file handed over to the app is a copy of its own, not needed once read.
        defer { InboxCopies.remove(file.url) }
        do {
            let data = try ClaudeExchangeFiles.readPlan(
                file.url, scope: file.scope, limit: FileLimits.activityFileBytes
            )
            return .parsed(try ActivityFileReader.read(data, fileName: file.path, archive: archive))
        } catch {
            return .failed(ActivityImportFailure(fileName: file.path, reason: error.localizedDescription))
        }
    }
}
