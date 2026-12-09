import Foundation

/// Review L27: iOS hands every file opened in the app ("Open in Capybara", share sheet) over as a
/// copy in the app's `Documents/Inbox`. The app removes a copy once it has read it; this picks the
/// ones left behind (an import abandoned, the app ended mid-read), so they don't pile up in the
/// app's storage and the phone's backup.
nonisolated public enum InboxCleanup {
    /// A copy this long in the folder has been read or given up on; a younger one may be a file
    /// handed over at this very launch, still to be read.
    public static let keepFor: TimeInterval = 3_600

    /// The names among `files` (name and when it was put in the folder) that may go; a file whose
    /// time is unknown stays.
    public static func stale(_ files: [(name: String, added: Date?)], now: Date) -> [String] {
        files.compactMap { file in
            guard let added = file.added, now.timeIntervalSince(added) >= keepFor else { return nil }
            return file.name
        }
    }
}
