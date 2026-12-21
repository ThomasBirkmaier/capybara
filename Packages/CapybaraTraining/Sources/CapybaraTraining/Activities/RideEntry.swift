import Foundation

/// One ridden ride in the Ride tab's lists (issue #592): trained in Capybara (a ridden
/// `TrainingDay`) or imported from a file (`ExternalActivity` of a cycling sport). Issue #1022:
/// under "All" in "All rides" an imported activity of another sport is an entry too.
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

    /// The sport: a ride trained in Capybara is one on the trainer, an imported activity keeps
    /// its own (issue #1022: the rows under "All" show it).
    public var sport: ActivitySport {
        switch self {
        case .trained: .indoorRide
        case .imported(let activity): activity.sport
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
        entries(days: days, activities: activities, profileID: profileID, scope: .rides)
    }

    /// What "All rides" lists for `scope`, newest first (issue #1022): the rides of the own
    /// profile (`profileID`) and every imported ride, and with `.all` also every imported activity
    /// of another sport. Imported activities belong to the own profile only; planned rides and a
    /// coached athlete's rides stay out.
    public static func entries(
        days: [TrainingDay], activities: [ExternalActivity], profileID: UUID?, scope: RideListScope
    ) -> [RideEntry] {
        let trained = days
            .filter { $0.isCycling && $0.status == .completed && $0.cycle?.block?.profile?.id == profileID }
            .map(RideEntry.trained)
        let imported = activities
            .filter { scope == .all || $0.sport.isCycling }
            .map(RideEntry.imported)
        return (trained + imported).sorted { $0.date > $1.date }
    }

    /// Whether an imported activity isn't a ride (issue #1022): only then does "All rides" offer
    /// its filter.
    public static func hasOtherSports(_ activities: [ExternalActivity]) -> Bool {
        activities.contains { !$0.sport.isCycling }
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

/// What "All rides" lists (issue #1022): the rides, as it opens, or with "All" also the imported
/// activities of other sports.
nonisolated public enum RideListScope: String, CaseIterable, Sendable {
    case rides
    case all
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
