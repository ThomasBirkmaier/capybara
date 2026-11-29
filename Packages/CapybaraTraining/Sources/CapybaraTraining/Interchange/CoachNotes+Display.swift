import Foundation

/// What the "Coach notes" page and its card on the Plan tab show (issue #662), as pure values so
/// the order and the "Changed" marks are tested here and the views stay thin.
nonisolated extension CoachNotes {
    /// Complaints that still matter, restrictions first, then the newest.
    public var openIssues: [Issue] {
        issues.filter { $0.status != .resolved }.sorted { lhs, rhs in
            if lhs.status != rhs.status { return lhs.status == .limited }
            if lhs.since != rhs.since { return (lhs.since ?? "") > (rhs.since ?? "") }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// Resolved complaints, the most recently resolved first.
    public var resolvedIssues: [Issue] {
        issues.filter { $0.status == .resolved }.sorted { lhs, rhs in
            if lhs.resolvedOn != rhs.resolvedOn { return (lhs.resolvedOn ?? "") > (rhs.resolvedOn ?? "") }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// Decisions, the newest first; the same day keeps the file's order.
    public var decisionsNewestFirst: [Decision] {
        decisions.enumerated().sorted { lhs, rhs in
            if lhs.element.date != rhs.element.date { return lhs.element.date > rhs.element.date }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The weekdays of `week`, Monday first, each with its kind (nil when the file leaves it out).
    public var weekDays: [(key: String, kind: DayKind?)] {
        guard let week else { return [] }
        return Week.dayKeys.map { (key: $0, kind: week.days[$0]) }
    }

    // MARK: - What changed

    /// What was added or edited after the athlete last opened the page.
    nonisolated public struct Changes: Equatable, Sendable {
        public var issues: Set<String> = []
        public var week = false
        public var agreements: Set<String> = []
        public var decisions: Set<String> = []
        public var preferences = false

        public init() {}

        public var count: Int {
            issues.count + agreements.count + decisions.count + (week ? 1 : 0) + (preferences ? 1 : 0)
        }

        public var isEmpty: Bool {
            issues.isEmpty && agreements.isEmpty && decisions.isEmpty && !week && !preferences
        }

        public var touchesIssues: Bool { !issues.isEmpty }
    }

    /// The newest `updatedAt` anywhere in the notebook: what the app remembers as "seen" once the
    /// page was opened. Both sides of the comparison in `changes(since:)` are then times Claude's
    /// side wrote, so neither the phone's clock nor a late iCloud sync can hide an edit.
    public var latestChange: Date {
        let stamps = issues.map(\.updatedAt) + agreements.map(\.updatedAt) + decisions.map(\.updatedAt)
            + [week?.updatedAt, preferences?.updatedAt].compactMap { $0 }
        return stamps.max() ?? updatedAt
    }

    /// Everything edited after `lastSeen` (a `latestChange` remembered earlier). `nil` (the page
    /// was never opened) marks nothing: a first notebook is all new, and marking every card would
    /// say nothing.
    public func changes(since lastSeen: Date?) -> Changes {
        var changes = Changes()
        guard let lastSeen else { return changes }
        changes.issues = Set(issues.filter { $0.updatedAt > lastSeen }.map(\.id))
        changes.week = (week?.updatedAt).map { $0 > lastSeen } ?? false
        changes.agreements = Set(agreements.filter { $0.updatedAt > lastSeen }.map(\.id))
        changes.decisions = Set(decisions.filter { $0.updatedAt > lastSeen }.map(\.id))
        changes.preferences = (preferences?.updatedAt).map { $0 > lastSeen } ?? false
        return changes
    }

    // MARK: - Card

    /// The facts behind the one line on the Plan tab's card; the app turns them into words.
    nonisolated public struct Headline: Equatable, Sendable {
        /// Titles of the complaints that restrict training, in page order.
        public var limited: [String]
        /// Complaints that are only watched.
        public var watching: Int
        public var changes: Int

        public init(limited: [String], watching: Int, changes: Int) {
            self.limited = limited
            self.watching = watching
            self.changes = changes
        }
    }

    public func headline(lastSeen: Date?) -> Headline {
        let open = openIssues
        return Headline(
            limited: open.filter { $0.status == .limited }.map(\.title),
            watching: open.count { $0.status == .watch },
            changes: changes(since: lastSeen).count
        )
    }
}
