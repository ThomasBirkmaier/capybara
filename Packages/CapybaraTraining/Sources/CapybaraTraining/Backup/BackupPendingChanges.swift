import Foundation

/// Whether the store holds changes the automatic backup hasn't written yet, kept in
/// `UserDefaults` so it survives a relaunch (issue #558).
///
/// Issue #894 (review D9): the flag used to be cleared before a write, so an app ended during the
/// write left changes marked as backed up that never were. Now every change counts up `count`; a
/// write remembers the count it started at and clears the flag only once it finished with no
/// newer change. Review D3: `since` notes when the oldest change still waiting came in, so the app
/// can tell a backup that hasn't succeeded for days (`isOverdue`) without opening Settings.
nonisolated public struct BackupPendingChanges {
    /// The flag's key, unchanged since #558 so an update keeps a waiting change.
    public static let pendingKey = "trainingBackup.pendingChanges"
    static let countKey = "trainingBackup.changeCount"
    static let sinceKey = "trainingBackup.pendingSince"
    /// Changes waiting longer than this without a backup make it overdue.
    public static let overdueAfter: TimeInterval = 3 * 86_400

    let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var hasPending: Bool { defaults.bool(forKey: Self.pendingKey) }

    /// When the oldest change still waiting came in; nil without one (or for a change from before
    /// #894, until the next one).
    public var since: Date? {
        hasPending ? defaults.object(forKey: Self.sinceKey) as? Date : nil
    }

    /// A save changed the store.
    public func markChanged(now: Date = Date()) {
        defaults.set(defaults.integer(forKey: Self.countKey) &+ 1, forKey: Self.countKey)
        markPending(now: now)
    }

    /// A write is about to start: the stamp to hand to `writeSucceeded`.
    public func beginWrite() -> Int {
        defaults.integer(forKey: Self.countKey)
    }

    /// The write that began at `stamp` (at `startedAt`) finished: what it held is backed up, so
    /// the flag clears unless a change came in since; then only that change waits, from the
    /// write's start on.
    public func writeSucceeded(stamp: Int, startedAt: Date) {
        guard defaults.integer(forKey: Self.countKey) == stamp else {
            defaults.set(startedAt, forKey: Self.sinceKey)
            return
        }
        defaults.set(false, forKey: Self.pendingKey)
        defaults.removeObject(forKey: Self.sinceKey)
    }

    /// A write failed or timed out: the changes stay waiting.
    public func writeFailed(now: Date = Date()) {
        markPending(now: now)
    }

    /// Changes have waited longer than `overdueAfter` although a folder is set up and the backup
    /// isn't held after a reinstall: the backup has been failing (folder gone, iCloud full or
    /// signed out) and the athlete should look.
    public func isOverdue(hasFolder: Bool, isHeld: Bool, now: Date = Date()) -> Bool {
        guard hasFolder, !isHeld, let since else { return false }
        return now.timeIntervalSince(since) > Self.overdueAfter
    }

    private func markPending(now: Date) {
        defaults.set(true, forKey: Self.pendingKey)
        if defaults.object(forKey: Self.sinceKey) == nil {
            defaults.set(now, forKey: Self.sinceKey)
        }
    }
}
