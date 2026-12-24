import Foundation

/// Which plan files in the exchange folder the app may still offer in this run (issue #442,
/// review import 1). A file is known by its path and its content: one imported, rejected or set
/// aside is never offered again with the same bytes, but a file saved later under the same name
/// with other content is a new plan. Claude reuses names ("<block> revision"), since the handled
/// file left `Plans/` for `Imported/` or `Rejected/`; judged by path alone, the corrected plan
/// stayed hidden until the app was launched again.
///
/// Pure bookkeeping; the controller reads the files and moves them.
nonisolated public struct InterchangePlanFileLedger: Equatable, Sendable {
    /// Imported or rejected in this run: path → content hash, nil for a file never read (too
    /// large), which stays settled by its path. Kept even after the file moved out of the folder,
    /// so a scan that listed it just before the move can't offer it twice.
    private var settled: [String: String?] = [:]
    /// Offered and discarded: path → content hash; offered again after a return to the foreground.
    private var discarded: [String: String] = [:]
    /// Couldn't be read or parsed (e.g. still syncing): skipped until a return to the foreground.
    private var unreadable: Set<String> = []

    public init() {}

    /// Whether the scan should read the file at `path` at all.
    public func mayRead(_ path: String) -> Bool {
        if unreadable.contains(path) { return false }
        if let hash = settled[path], hash == nil { return false }
        return true
    }

    /// Whether the file at `path`, read with `contentHash`, is to be offered: not imported,
    /// rejected or discarded with these bytes in this run.
    public func offers(_ path: String, contentHash: String) -> Bool {
        guard mayRead(path) else { return false }
        if let hash = settled[path], hash == contentHash { return false }
        return discarded[path] != contentHash
    }

    /// Imported or rejected; `contentHash` nil for a file that wasn't read.
    public mutating func settle(_ path: String, contentHash: String?) {
        settled[path] = .some(contentHash)
        discarded[path] = nil
    }

    /// A file settled unread (too large) left the folder: a new file under its name is read
    /// again. One settled with its content stays settled, as a scan may have read it just before.
    public mutating func movedOut(_ path: String) {
        if let hash = settled[path], hash == nil { settled[path] = nil }
    }

    /// Offered and set aside by the athlete.
    public mutating func discard(_ path: String, contentHash: String) {
        discarded[path] = contentHash
    }

    /// Not readable or not (complete) JSON yet.
    public mutating func markUnreadable(_ path: String) {
        unreadable.insert(path)
    }

    /// A real return from the background: discarded and unreadable files count again; settled ones
    /// stay settled.
    public mutating func returnToForeground() {
        discarded.removeAll()
        unreadable.removeAll()
    }
}
