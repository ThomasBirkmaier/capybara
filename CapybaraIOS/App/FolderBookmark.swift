import Foundation

/// A folder the athlete picked, kept as a bookmark in the user defaults (the backup folder, the
/// Claude folder). Review L49 (issue #898): one resolution for both, refreshing a stale bookmark.
enum FolderBookmark {
    enum Resolved {
        case notConfigured
        case unavailable
        case folder(URL)
    }

    static func resolve(key: String, defaults: UserDefaults = .standard) -> Resolved {
        guard let bookmark = defaults.data(forKey: key) else { return .notConfigured }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale
        ) else { return .unavailable }
        if isStale {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData(
                options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil
            ) {
                defaults.set(fresh, forKey: key)
            }
        }
        return .folder(url)
    }
}
