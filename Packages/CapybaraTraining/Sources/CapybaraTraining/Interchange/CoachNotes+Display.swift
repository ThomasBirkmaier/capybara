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

    /// Issue #1062: decisions as the page lists them — those noted but not in the plan yet first,
    /// then the rest; each part newest first, the same day in the file's order. Issue #1073: the
    /// ones that ended (`until` passed) come last, newest first.
    public func decisionsForDisplay(today: String) -> [Decision] {
        let newest = decisionsNewestFirst
        let holding = newest.filter { !$0.hasEnded(today: today) }
        return holding.filter(\.isOpenInPlan) + holding.filter { !$0.isOpenInPlan }
            + newest.filter { $0.hasEnded(today: today) }
    }

    /// Issue #1073: agreements in file order, the ones that ended last.
    public func agreementsForDisplay(today: String) -> [Agreement] {
        agreements.filter { !$0.hasEnded(today: today) } + agreements.filter { $0.hasEnded(today: today) }
    }

    /// Issue #1073: complaints that count on `today` (open, not lapsed), in `openIssues` order.
    public func issuesRightNow(today: String, calendar: Calendar) -> [Issue] {
        openIssues.filter { $0.currency(today: today, calendar: calendar) != .lapsed }
    }

    /// Issue #1073: complaints that no longer count — resolved, or lapsed without a recheck —, the
    /// most recently ended first.
    public func pastIssues(today: String, calendar: Calendar) -> [Issue] {
        func ended(_ issue: Issue) -> String {
            issue.status == .resolved ? (issue.resolvedOn ?? "") : (issue.lapseDay(calendar: calendar) ?? "")
        }
        return issues.filter {
            let currency = $0.currency(today: today, calendar: calendar)
            return currency == .resolved || currency == .lapsed
        }.sorted { lhs, rhs in
            if ended(lhs) != ended(rhs) { return ended(lhs) > ended(rhs) }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// Issue #1073: the journal, the newest day first; within a day the latest written first.
    public var journalNewestFirst: [JournalEntry] {
        journal.enumerated().sorted { lhs, rhs in
            if lhs.element.date != rhs.element.date { return lhs.element.date > rhs.element.date }
            return lhs.offset > rhs.offset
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
        public var journal: Set<String> = []

        public init() {}

        public var count: Int {
            issues.count + agreements.count + decisions.count + journal.count + (week ? 1 : 0)
                + (preferences ? 1 : 0)
        }

        public var isEmpty: Bool {
            issues.isEmpty && agreements.isEmpty && decisions.isEmpty && journal.isEmpty && !week && !preferences
        }
    }

    /// The newest `updatedAt` anywhere in the notebook: what the app remembers as "seen" once the
    /// page was opened. Both sides of the comparison in `changes(since:)` are then times Claude's
    /// side wrote, so neither the phone's clock nor a late iCloud sync can hide an edit.
    public var latestChange: Date {
        let stamps = issues.map(\.updatedAt) + agreements.map(\.updatedAt) + decisions.map(\.updatedAt)
            + journal.map(\.updatedAt) + [week?.updatedAt, preferences?.updatedAt].compactMap { $0 }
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
        changes.journal = Set(journal.filter { $0.updatedAt > lastSeen }.map(\.id))
        return changes
    }

    // MARK: - Card

    /// The facts behind the one line on the Plan tab's card; the app turns them into words.
    nonisolated public struct Headline: Equatable, Sendable {
        /// Titles of the complaints that restrict training, in page order.
        public var limited: [String]
        /// Complaints that are only watched.
        public var watching: Int
        /// Issue #1073: open complaints whose recheck day has come; they count in neither of the
        /// two above.
        public var toCheck: Int
        public var changes: Int

        public init(limited: [String], watching: Int, toCheck: Int = 0, changes: Int) {
            self.limited = limited
            self.watching = watching
            self.toCheck = toCheck
            self.changes = changes
        }
    }

    /// Issue #1073: only confirmed complaints restrict or are watched; unconfirmed ones are counted
    /// as "to check" and lapsed ones not at all.
    public func headline(lastSeen: Date?, today: String, calendar: Calendar) -> Headline {
        let open = openIssues
        let current = open.filter { $0.currency(today: today, calendar: calendar) == .current }
        return Headline(
            limited: current.filter { $0.status == .limited }.map(\.title),
            watching: current.count { $0.status == .watch },
            toCheck: open.count { $0.currency(today: today, calendar: calendar) == .unconfirmed },
            changes: changes(since: lastSeen).count
        )
    }
}
