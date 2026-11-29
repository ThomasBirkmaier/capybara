import Foundation

/// Where everything lives in the Claude exchange folder (issue #625). One subfolder per job, the
/// same inside each coached athlete's folder:
///
///     README.txt
///     Export/              the app writes, Claude reads (capybara-context.json, capybara-history.json)
///     Plans/               Claude drops .capyplan files here
///       Imported/          plans the app took over
///       Rejected/          plans it refused, each with <file>.errors.txt
///     Athletes/<name>/     a coached athlete: README.txt, Export/, Plans/
///     FIT/                 copies of the FIT files shared to Strava (own folder only)
///     Claude Desktop/      the Mac extension and its guide (own folder only, issue #620)
///     Coach/               coach-notes.json, the notebook Claude keeps and the app shows (#662);
///                          the same inside each coached athlete's folder
///
/// Before #625 everything lay loose in the folder (`imported/`, `rejected/`, `fit/`, `athletes/`,
/// the export files and waiting plans next to them). `tidyLegacyLayout` moves an old folder into
/// this layout; it runs before every export and plan scan, so a plan an older Claude extension
/// still saves into the folder itself reaches `Plans/` as well. The MCP server reads the old
/// places as a fallback until the app moved them.
nonisolated public enum InterchangeFolderLayout {
    public static let exportDirectory = "Export"
    public static let plansDirectory = "Plans"
    /// Inside `Plans/`.
    public static let importedDirectory = "Imported"
    /// Inside `Plans/`.
    public static let rejectedDirectory = "Rejected"
    public static let fitDirectory = "FIT"
    /// Holds `CoachNotes.fileName` (issue #662). The Claude extension writes it, the app reads.
    public static let coachDirectory = "Coach"

    /// `Plans/Imported`, relative to an athlete's folder.
    public static var importedPath: String { "\(plansDirectory)/\(importedDirectory)" }
    /// `Plans/Rejected`, relative to an athlete's folder.
    public static var rejectedPath: String { "\(plansDirectory)/\(rejectedDirectory)" }

    /// The names of the layout before #625.
    public enum Legacy {
        public static let importedDirectory = "imported"
        public static let rejectedDirectory = "rejected"
        public static let fitDirectory = "fit"
        public static let athletesDirectory = "athletes"
    }

    // MARK: - Paths

    /// `Export/<file>` in `athleteFolder` (the exchange folder or `Athletes/<name>/`).
    public static func exportFile(_ name: String, in athleteFolder: URL) -> URL {
        athleteFolder.appending(path: exportDirectory, directoryHint: .isDirectory).appending(path: name)
    }

    /// `Coach/coach-notes.json` in `athleteFolder` (the exchange folder or `Athletes/<name>/`).
    public static func coachNotesFile(in athleteFolder: URL) -> URL {
        athleteFolder.appending(path: coachDirectory, directoryHint: .isDirectory)
            .appending(path: CoachNotes.fileName)
    }

    public static func plansFolder(in athleteFolder: URL) -> URL {
        athleteFolder.appending(path: plansDirectory, directoryHint: .isDirectory)
    }

    // MARK: - Moving an old folder

    /// The file operations `tidyLegacyLayout` uses, so the app can coordinate them
    /// (`NSFileCoordinator`, iCloud) and tests can use plain `FileManager` calls.
    public struct FileOperations {
        public var move: (URL, URL) throws -> Void
        public var remove: (URL) throws -> Void

        public init(move: @escaping (URL, URL) throws -> Void, remove: @escaping (URL) throws -> Void) {
            self.move = move
            self.remove = remove
        }

        /// Uncoordinated `FileManager` moves and deletes.
        public static var plain: FileOperations {
            FileOperations(
                move: { try FileManager.default.moveItem(at: $0, to: $1) },
                remove: { try FileManager.default.removeItem(at: $0) }
            )
        }
    }

    /// Moves whatever of the layout before #625 is in `folder` into the current one: the export
    /// files into `Export/` (dropped when `Export/` already holds a newer one), plans lying in the
    /// folder itself into `Plans/` (skipped when `includeLoosePlans` is false, e.g. while a plan
    /// is open for import), `imported/` and `rejected/` into `Plans/`, `fit/` into `FIT/` and
    /// `athletes/` into `Athletes/`, each coached athlete's folder the same way. Never overwrites a
    /// plan: a name that's taken gets a timestamp prefix. Best effort: an item that can't be moved
    /// stays and is tried again next time. Returns the paths it moved (relative, `from → to`).
    @discardableResult
    public static func tidyLegacyLayout(
        in folder: URL, includeLoosePlans: Bool = true, operations: FileOperations = .plain, now: Date = Date()
    ) -> [String] {
        var tidier = Tidier(operations: operations, now: now, includeLoosePlans: includeLoosePlans)
        tidier.tidyAthleteFolder(folder)
        tidier.renameDirectory(Legacy.fitDirectory, to: fitDirectory, in: folder)
        tidier.renameDirectory(Legacy.athletesDirectory, to: InterchangeAthlete.foldersDirectory, in: folder)
        let athletes = folder.appending(path: InterchangeAthlete.foldersDirectory, directoryHint: .isDirectory)
        for name in Tidier.entries(of: athletes) where !name.hasPrefix(".") {
            let athlete = athletes.appending(path: name, directoryHint: .isDirectory)
            guard Tidier.isDirectory(athlete) else { continue }
            tidier.tidyAthleteFolder(athlete)
        }
        return tidier.moved
    }

    private struct Tidier {
        var operations: FileOperations
        var now: Date
        var includeLoosePlans: Bool
        var moved: [String] = []

        /// One athlete's folder: export files, loose plans, `imported/` and `rejected/`.
        mutating func tidyAthleteFolder(_ folder: URL) {
            let names = Self.entries(of: folder)
            for name in [InterchangeCompactExport.contextFileName, InterchangeCompactExport.historyFileName]
            where names.contains(name) {
                let target = InterchangeFolderLayout.exportFile(name, in: folder)
                if Self.exists(target) {
                    // The app already writes into Export/: the loose copy is an outdated one.
                    try? operations.remove(folder.appending(path: name))
                } else {
                    moveItem(folder.appending(path: name), to: target)
                }
            }
            if includeLoosePlans {
                for name in names where InterchangePlan.isPlanFileName(name) {
                    moveKeepingBoth(folder.appending(path: name), into: InterchangeFolderLayout.plansFolder(in: folder))
                }
            }
            let layout = InterchangeFolderLayout.self
            renameDirectory(Legacy.importedDirectory, to: layout.importedPath, in: folder, names: names)
            renameDirectory(Legacy.rejectedDirectory, to: layout.rejectedPath, in: folder, names: names)
        }

        /// Moves `folder/<legacy>` to `folder/<target>`, merging into a target that exists
        /// already. Works for a rename that only changes case (`fit` → `FIT`) on a file system
        /// that ignores case, by way of a temporary name.
        mutating func renameDirectory(_ legacy: String, to target: String, in folder: URL, names: [String]? = nil) {
            let names = names ?? Self.entries(of: folder)
            guard names.contains(legacy) else { return }
            let source = folder.appending(path: legacy, directoryHint: .isDirectory)
            guard Self.isDirectory(source) else { return }
            let destination = folder.appending(path: target, directoryHint: .isDirectory)
            let caseOnly = legacy.lowercased() == target.lowercased()
            if caseOnly, names.contains(target) == false {
                // Same folder on a case-insensitive volume: rename it in two steps.
                let temporary = folder.appending(path: "\(legacy)-\(UUID().uuidString)", directoryHint: .isDirectory)
                guard (try? operations.move(source, temporary)) != nil else { return }
                if (try? operations.move(temporary, destination)) != nil {
                    moved.append("\(legacy) → \(target)")
                } else {
                    try? operations.move(temporary, source)
                }
                return
            }
            guard Self.exists(destination) else {
                moveItem(source, to: destination)
                return
            }
            // Both exist: move the old folder's files over, then drop it once only hidden ones are left.
            for name in Self.entries(of: source) where !name.hasPrefix(".") {
                moveKeepingBoth(source.appending(path: name), into: destination)
            }
            if Self.entries(of: source).allSatisfy({ $0.hasPrefix(".") }) {
                try? operations.remove(source)
            }
        }

        /// Moves `item` into `directory`, prefixing a timestamp when its name is taken there.
        mutating func moveKeepingBoth(_ item: URL, into directory: URL) {
            let name = item.lastPathComponent
            var target = directory.appending(path: name)
            if Self.exists(target) {
                target = directory.appending(path: "\(Int(now.timeIntervalSince1970))-\(name)")
            }
            guard !Self.exists(target) else { return }
            moveItem(item, to: target)
        }

        mutating func moveItem(_ source: URL, to target: URL) {
            try? FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            guard (try? operations.move(source, target)) != nil else { return }
            moved.append("\(source.lastPathComponent) → \(target.deletingLastPathComponent().lastPathComponent)/")
        }

        static func entries(of folder: URL) -> [String] {
            (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        }

        static func exists(_ url: URL) -> Bool {
            FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        }

        static func isDirectory(_ url: URL) -> Bool {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
    }
}
