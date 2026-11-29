import Foundation
import SwiftData

/// Issue #592: where the imported activities' series sit beside the backup files. One file per
/// activity in the subfolder `Activities`, named by the activity's id and holding exactly its
/// `ExternalActivity.seriesData`. A series hardly ever changes after the import, so each file
/// is written once and every later backup only adds the files of newly imported activities;
/// the one exception, a second import adding the left/right balance (issue #593), is written
/// again by the app's backup controller.
nonisolated public enum TrainingBackupActivityFiles {
    public static let folderName = "Activities"
    public static let fileExtension = "capyseries"

    public static func fileName(for id: UUID) -> String {
        "\(id.uuidString).\(fileExtension)"
    }

    /// The activity id a series file is named by; nil for any other file.
    public static func activityID(fromFileName name: String) -> UUID? {
        let suffix = ".\(fileExtension)"
        guard name.hasSuffix(suffix) else { return nil }
        return UUID(uuidString: String(name.dropLast(suffix.count)))
    }

    /// The series of the store's activities among `ids`, for writing the files that are missing.
    @MainActor
    public static func series(ids: Set<UUID>, in context: ModelContext) throws -> [UUID: Data] {
        guard !ids.isEmpty else { return [:] }
        var series: [UUID: Data] = [:]
        for activity in try context.fetch(FetchDescriptor<ExternalActivity>()) where ids.contains(activity.id) {
            if let data = activity.seriesData { series[activity.id] = data }
        }
        return series
    }

    /// Only the flagged activities, so the check at every launch doesn't fault in all of them.
    private static var missingDescriptor: FetchDescriptor<ExternalActivity> {
        FetchDescriptor<ExternalActivity>(predicate: #Predicate<ExternalActivity> { $0.seriesMissing == true })
    }

    /// Issue #637: the activities still waiting for the series a restore couldn't read.
    @MainActor
    public static func idsMissingSeries(in context: ModelContext) throws -> Set<UUID> {
        Set(try context.fetch(missingDescriptor).filter { $0.seriesData == nil }.map(\.id))
    }

    /// Issue #637: puts the series of `series` (by activity id, read from the files) back into
    /// the activities still missing theirs and saves. Bytes that don't decode as a series are
    /// skipped, so a damaged file never replaces the wait for a good one. Returns how many came
    /// back.
    @MainActor
    @discardableResult
    public static func fillMissingSeries(_ series: [UUID: Data], in context: ModelContext) throws -> Int {
        var filled = 0
        var changed = false
        for activity in try context.fetch(missingDescriptor) {
            if activity.seriesData != nil {
                // Filled another way meanwhile (a second import of the same ride).
                activity.seriesMissing = false
                changed = true
                continue
            }
            guard let data = series[activity.id], ActivitySeries(data: data) != nil else { continue }
            activity.replaceSeries(data)
            activity.seriesMissing = false
            filled += 1
            changed = true
        }
        if changed { try context.saveChangesOrThrow() }
        return filled
    }

    /// Issue #637: the athlete gives up on the series that can't come back any more (the file
    /// is gone everywhere). The activities keep their summary; later backups stop expecting a
    /// series for them. Returns how many were waiting.
    @MainActor
    @discardableResult
    public static func stopWaitingForMissingSeries(in context: ModelContext) throws -> Int {
        let waiting = try context.fetch(missingDescriptor)
        guard !waiting.isEmpty else { return 0 }
        for activity in waiting {
            activity.seriesMissing = false
        }
        try context.saveChangesOrThrow()
        return waiting.count
    }
}
