import Foundation

/// Whether two picked folders are the same folder (issue #567). Settings › Backup warns when the
/// backup folder is the Claude exchange folder; two different folders that merely share a name
/// (e.g. two "Capybara" folders in different places in iCloud Drive) must not trigger it, so this
/// compares the full, normalized path, never the folder name.
public enum FolderIdentity {

    public static func isSameFolder(_ lhs: URL, _ rhs: URL) -> Bool {
        normalizedPath(lhs) == normalizedPath(rhs)
    }

    /// Standardized (`.`/`..` removed), symlinks resolved (e.g. `/private/var` vs `/var`), and
    /// without a trailing slash, so a directory URL and its plain path compare equal.
    static func normalizedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}
