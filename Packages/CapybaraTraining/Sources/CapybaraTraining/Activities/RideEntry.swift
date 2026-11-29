import Foundation

/// One ridden ride in the Ride tab's lists (issue #592): trained in Capybara (a ridden
/// `TrainingDay`) or imported from a file (`ExternalActivity` of a cycling sport).
public enum RideEntry: Identifiable {
    case trained(TrainingDay)
    case imported(ExternalActivity)

    public var id: UUID {
        switch self {
        case .trained(let day): day.id
        case .imported(let activity): activity.id
        }
    }

    /// When it was ridden.
    public var date: Date {
        switch self {
        case .trained(let day): RideHistory.riddenAt(day)
        case .imported(let activity): activity.startDate
        }
    }

    /// Whether its name or, for an imported ride, its description contains `query`, ignoring
    /// case and accents (issue #622: finding an old ride in "All rides"). A blank query matches.
    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        let texts = switch self {
        case .trained(let day): [day.rideName]
        case .imported(let activity): [activity.name, activity.notes]
        }
        return texts.contains { $0.localizedStandardContains(query) }
    }

    /// One month of rides, newest first.
    public struct Month: Identifiable {
        public let start: Date
        public let entries: [RideEntry]
        public var id: Date { start }
    }

    /// The rides of the own profile (`profileID`) and every imported ride, newest first. Other
    /// imported sports aren't rides and stay out.
    public static func rides(
        days: [TrainingDay], activities: [ExternalActivity], profileID: UUID?
    ) -> [RideEntry] {
        let trained = days
            .filter { $0.isCycling && $0.status == .completed && $0.cycle?.block?.profile?.id == profileID }
            .map(RideEntry.trained)
        let imported = activities.filter(\.sport.isCycling).map(RideEntry.imported)
        return (trained + imported).sorted { $0.date > $1.date }
    }

    /// `entries` (newest first) by month, newest month first.
    /// Performance review N4: each month's entries are gathered once, not copied per entry.
    public static func byMonth(_ entries: [RideEntry], calendar: Calendar = .current) -> [Month] {
        var groups: [(start: Date, entries: [RideEntry])] = []
        for entry in entries {
            let start = calendar.dateInterval(of: .month, for: entry.date)?.start ?? entry.date
            if groups.last?.start == start {
                groups[groups.count - 1].entries.append(entry)
            } else {
                groups.append((start, [entry]))
            }
        }
        return groups.map { Month(start: $0.start, entries: $0.entries) }
    }
}

/// Issue #592: the FIT copies Capybara drops into the Claude exchange folder's `FIT/` (issue
/// #445) are only for uploading from the Mac, so only the last four weeks are kept.
nonisolated public enum FitCopyPolicy {
    public static let keptDays = 28

    /// The `.fit` files among `files` (name, modification date) older than `keptDays` before
    /// `now`. Any other file is never deleted.
    public static func filesToDelete(_ files: [(name: String, modified: Date)], now: Date) -> [String] {
        let cutoff = now.addingTimeInterval(-TimeInterval(keptDays) * 86_400)
        return files
            .filter { $0.name.lowercased().hasSuffix(".fit") && $0.modified < cutoff }
            .map(\.name)
            .sorted()
    }
}
