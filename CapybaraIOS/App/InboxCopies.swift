import CapybaraTraining
import Foundation

/// The copies iOS puts in `Documents/Inbox` for a file opened in the app (review L27): removed
/// once read, and at launch whatever an earlier run left there (`InboxCleanup`).
nonisolated enum InboxCopies {
    static var folder: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appending(path: "Inbox", directoryHint: .isDirectory)
    }

    /// Removes `url` when it is such a copy; any other file (one in a folder the athlete picked)
    /// stays.
    static func remove(_ url: URL) {
        guard let folder else { return }
        let inbox = folder.standardizedFileURL.path
        guard url.standardizedFileURL.path.hasPrefix(inbox) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes the copies left from earlier runs.
    static func removeStale(now: Date = .now) {
        guard let folder,
              let urls = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey]
              )
        else { return }
        let files = urls.map { url in
            (name: url.lastPathComponent,
             added: (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate)
        }
        for name in InboxCleanup.stale(files, now: now) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
