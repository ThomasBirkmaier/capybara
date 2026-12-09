import Foundation

/// When the automatic backup (issue #558) writes, what its files are called, and which old ones
/// it removes. Pure, so `TrainingBackupController` in the app only wires it to the scene phase,
/// the session finish and the folder.
nonisolated public enum TrainingBackupPolicy {

    /// What asks for a backup.
    nonisolated public enum Trigger: Sendable {
        /// A strength session or a ride was just finished.
        case sessionEnded
        /// The app is going to the background.
        case background
        /// "Back up now" on the Backup screen.
        case manual
        /// Code review N-A: the app came to the front with changes that waited longer than
        /// `BackupPendingChanges.overdueAfter`; it tries once before it tells the athlete.
        case catchUp
    }

    /// While a session runs, backgrounding (locking the phone between sets) backs up at most this
    /// often; the finish itself always does.
    public static let runningSessionInterval: TimeInterval = 30 * 60
    /// The newest files that are always kept.
    public static let keepNewest = 3
    /// Days back for which the newest file of each day is kept as well.
    public static let keepDays = 14

    public static let fileNamePrefix = "Capybara-Backup "

    public static func shouldBackUp(
        _ trigger: Trigger, hasChanges: Bool, sessionRunning: Bool, lastBackupAt: Date?, now: Date
    ) -> Bool {
        switch trigger {
        case .manual, .sessionEnded:
            return true
        case .catchUp:
            return hasChanges
        case .background:
            guard hasChanges else { return false }
            guard sessionRunning, let lastBackupAt else { return true }
            return now.timeIntervalSince(lastBackupAt) >= runningSessionInterval
        }
    }

    /// `Capybara-Backup 2026-11-24 08-12-05Z.capybackup`: the moment in UTC, so the order holds
    /// across time zones and daylight-saving changes; it sorts by name in Files and needs no
    /// characters iCloud Drive or Finder dislike. The app shows the moment in local time.
    public static func fileName(for date: Date) -> String {
        fileNamePrefix + formatter.string(from: date) + "." + TrainingBackup.fileExtension
    }

    /// The moment a backup file name was written for; nil for any other file.
    public static func date(fromFileName name: String) -> Date? {
        let suffix = "." + TrainingBackup.fileExtension
        guard name.hasPrefix(fileNamePrefix), name.hasSuffix(suffix) else { return nil }
        let stamp = name.dropFirst(fileNamePrefix.count).dropLast(suffix.count)
        return formatter.date(from: String(stamp))
    }

    /// The backup files among `names` that may go: everything except the `keepNewest` newest, the
    /// newest of each of the last `keepDays` days (days in `calendar`'s time zone) and the largest
    /// among those whose size `sizes` knows (in bytes, by name). Files that aren't backups are
    /// never named. The app deletes only those of them it wrote itself.
    ///
    /// Issue #895 (review L19): the largest backup stays however old it is. Data normally only
    /// grows, so that is the newest anyway; but when most of it was lost by mistake, two weeks of
    /// small backups would otherwise push out every one that still held it.
    public static func filesToDelete(
        _ names: [String], sizes: [String: Int] = [:], now: Date, calendar: Calendar = .current
    ) -> [String] {
        let dated = names
            .compactMap { name in date(fromFileName: name).map { (name, $0) } }
            .sorted { $0.1 > $1.1 }
        var keep = Set(dated.prefix(keepNewest).map(\.0))
        // Newest first, so of equal sizes the newest counts.
        var largest: (name: String, size: Int)?
        for (name, _) in dated {
            if let size = sizes[name], size > largest?.size ?? -1 { largest = (name, size) }
        }
        if let largest { keep.insert(largest.name) }
        let today = calendar.startOfDay(for: now)
        guard let earliest = calendar.date(byAdding: .day, value: -(keepDays - 1), to: today) else { return [] }
        var seenDays = Set<Date>()
        for (name, date) in dated {
            let day = calendar.startOfDay(for: date)
            guard day >= earliest, seenDays.insert(day).inserted else { continue }
            keep.insert(name)
        }
        return dated.map(\.0).filter { !keep.contains($0) }
    }

    /// Built once (performance review N6). `DateFormatter` is thread-safe for formatting and
    /// parsing and is never mutated after this.
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss'Z'"
        return formatter
    }()
}
