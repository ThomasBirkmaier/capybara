import Foundation
import OSLog

/// Issue #894 (review D1): a copy of the store files before the first start of a new build, the
/// riskiest moment there is (a schema change the automatic migration can't handle, a bug in a
/// one-time data fix). It works without a backup folder, which is optional. The copies sit in
/// Application Support/Before update, are left out of the iPhone's own backup, and only the
/// `keep` newest stay.
nonisolated public enum StoreSafetyCopy {
    public static let defaultsKey = "storeSafetyCopy.lastBuild"
    public static let keep = 2

    /// The folder the copies go into, next to the store.
    public static func folder(besides storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent().appending(path: "Before update", directoryHint: .isDirectory)
    }

    /// The store, its `-wal` and `-shm` files and its support folder (`.default_SUPPORT`, where
    /// SwiftData keeps the ride samples and series stored outside the database), those that exist.
    public static func storeFiles(at storeURL: URL, fileManager: FileManager = .default) -> [URL] {
        let name = storeURL.lastPathComponent
        let support = "." + storeURL.deletingPathExtension().lastPathComponent + "_SUPPORT"
        let directory = storeURL.deletingLastPathComponent()
        return [name, name + "-wal", name + "-shm", support]
            .map { directory.appending(path: $0) }
            .filter { fileManager.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    /// A copy still being written; skipped when listing and pruning, removed by the next attempt.
    static let partialSuffix = ".partial"

    /// Copies the store files aside when `build` differs from the build that last made a copy.
    /// Returns whether a copy was made. A first install without a store copies nothing but
    /// remembers the build; a failed copy is tried again at the next launch.
    @discardableResult
    public static func makeIfNewBuild(
        storeURL: URL, build: String, defaults: UserDefaults = .standard, now: Date = Date(),
        fileManager: FileManager = .default
    ) -> Bool {
        guard defaults.string(forKey: defaultsKey) != build else { return false }
        let files = storeFiles(at: storeURL, fileManager: fileManager)
        guard !files.isEmpty else {
            defaults.set(build, forKey: defaultsKey)
            return false
        }
        let base = folder(besides: storeURL)
        var name = folderName(for: now)
        var counter = 2
        while fileManager.fileExists(atPath: base.appending(path: name).path(percentEncoded: false)) {
            name = folderName(for: now) + " \(counter)"
            counter += 1
        }
        let target = base.appending(path: name, directoryHint: .isDirectory)
        // Written under a temporary name and renamed once whole: a launch iOS ends halfway (a
        // background launch, a big store) leaves no half copy that pruning would count.
        let partial = base.appending(path: name + partialSuffix, directoryHint: .isDirectory)
        removePartials(in: base, fileManager: fileManager)
        do {
            try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)
            var excluded = URLResourceValues()
            excluded.isExcludedFromBackup = true
            var baseURL = base
            try baseURL.setResourceValues(excluded)
            // On APFS a copy is a clone: instant, and no extra space until the store changes.
            for file in files {
                try fileManager.copyItem(at: file, to: partial.appending(path: file.lastPathComponent))
            }
            try fileManager.moveItem(at: partial, to: target)
        } catch {
            try? fileManager.removeItem(at: partial)
            Logger.persistence.error("Store copy before the update failed: \(error.localizedDescription)")
            return false
        }
        defaults.set(build, forKey: defaultsKey)
        prune(base, fileManager: fileManager)
        return true
    }

    /// The whole copies, oldest first.
    public static func copies(besides storeURL: URL, fileManager: FileManager = .default) -> [URL] {
        let base = folder(besides: storeURL)
        return copyNames(in: base, fileManager: fileManager)
            .map { base.appending(path: $0, directoryHint: .isDirectory) }
    }

    private static func copyNames(in base: URL, fileManager: FileManager) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: base.path(percentEncoded: false))) ?? [])
            .filter { !$0.hasPrefix(".") && !$0.hasSuffix(partialSuffix) }
            .sorted()
    }

    private static func prune(_ base: URL, fileManager: FileManager) {
        for name in copyNames(in: base, fileManager: fileManager).dropLast(keep) {
            try? fileManager.removeItem(at: base.appending(path: name))
        }
    }

    private static func removePartials(in base: URL, fileManager: FileManager) {
        let names = (try? fileManager.contentsOfDirectory(atPath: base.path(percentEncoded: false))) ?? []
        for name in names where name.hasSuffix(partialSuffix) {
            try? fileManager.removeItem(at: base.appending(path: name))
        }
    }

    /// `2026-12-07 18-05-12Z`: sorts by name, UTC, no characters a file system dislikes; a second
    /// copy within the same second gets a counter (`makeIfNewBuild`).
    private static func folderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss'Z'"
        return formatter.string(from: date)
    }
}
