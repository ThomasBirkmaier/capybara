import Foundation
import SwiftData

/// Issue #899: the order of a restore, in the package so it is tested. The data in the store is
/// kept first (the app's safety copy); only once that worked is the backup checked and put in.
extension TrainingBackupRestorer {

    /// Where a restore stopped; the store is unchanged either way.
    public enum Stop: Error {
        /// The current data couldn't be built or kept, so nothing was replaced.
        case currentNotKept(any Error)
        /// The backup was refused or couldn't be saved.
        case notRestored(any Error)
    }

    /// Keeps what the store holds now through `keep` (the current backup and its activities'
    /// series), then validates `backup`, tells `willReplaceData` and replaces the store with it.
    /// Returns the activities that came back without their series, like `restore`.
    @discardableResult
    public static func restoreKeepingCurrent(
        _ backup: TrainingBackup, series: [UUID: Data] = [:], into context: ModelContext,
        current: () throws -> TrainingBackup,
        keep: (TrainingBackup, [UUID: Data]) throws -> Void,
        willReplaceData: () -> Void = {}
    ) throws -> Set<UUID> {
        do {
            let now = try current()
            try keep(now, try TrainingBackupActivityFiles.series(ids: now.activityIDsWithSeries, in: context))
        } catch {
            throw Stop.currentNotKept(error)
        }
        do {
            try validate(backup)
            willReplaceData()
            return try restore(backup, into: context, activitySeries: series)
        } catch {
            throw Stop.notRestored(error)
        }
    }
}
