import Foundation

/// Issue #1073: which notebook entries still count. Old notes mustn't make the planning defensive,
/// so they stop counting by themselves, by rules computed here for the app and the Claude Desktop
/// extension alike:
///
/// - An open complaint is `current` until its recheck day (`Issue.recheckOn`, else
///   `Rules.defaultRecheckDays` after its last change), `unconfirmed` from that day on (a question
///   to ask, not a restriction) and `lapsed` `Rules.lapseDays` later: it no longer counts.
/// - A resolved complaint stays in view `Rules.resolvedShownDays` after it was resolved.
/// - An agreement or a decision ends after its `until` day.
/// - The journal's default view is its last `Rules.journalDays` days.
///
/// Everything else stays in the file as the archive. Days are `yyyy-MM-dd` strings in the
/// athlete's calendar; "today" is passed in, so the rules are the same on the phone and the Mac.
nonisolated public extension CoachNotes {
    enum Rules {
        /// Days after its last change when a complaint without a recheck day is asked about again.
        public static let defaultRecheckDays = 28
        /// The furthest a recheck day may lie ahead when Claude sets one.
        public static let maxRecheckDays = 56
        /// Days after the recheck day when an unconfirmed complaint lapses.
        public static let lapseDays = 28
        /// Days a resolved complaint stays in view after it was resolved.
        public static let resolvedShownDays = 28
        /// Days of the journal the default view shows.
        public static let journalDays = 56
    }

    /// Where a complaint stands on a given day.
    enum IssueCurrency: String, Sendable, CaseIterable {
        /// Open and confirmed: it counts as the notebook says.
        case current
        /// Open, but its recheck day has come: ask the athlete before planning around it.
        case unconfirmed
        /// Open, but unconfirmed for `Rules.lapseDays`: it no longer counts.
        case lapsed
        case resolved
    }

    /// `day` (`yyyy-MM-dd`) moved by `days` in `calendar`; nil when `day` isn't a real date.
    static func day(_ day: String, adding days: Int, calendar: Calendar) -> String? {
        guard let date = date(fromDay: day, calendar: calendar),
              let moved = calendar.date(byAdding: .day, value: days, to: date) else { return nil }
        return self.day(from: moved, calendar: calendar)
    }

    /// The whole days from `earlier` to `later` (both `yyyy-MM-dd`); nil when one isn't a date.
    static func days(from earlier: String, to later: String, calendar: Calendar) -> Int? {
        guard let start = date(fromDay: earlier, calendar: calendar),
              let end = date(fromDay: later, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: start, to: end).day
    }

    /// Complaints that are open but unconfirmed on `today`, in page order.
    func unconfirmedIssues(today: String, calendar: Calendar) -> [Issue] {
        openIssues.filter { $0.currency(today: today, calendar: calendar) == .unconfirmed }
    }

    /// Complaints that lapsed within the last `Rules.lapseDays` before `today`: no longer counted,
    /// but recent enough to mention once.
    func recentlyLapsedIssues(today: String, calendar: Calendar) -> [Issue] {
        openIssues.filter { issue in
            guard issue.currency(today: today, calendar: calendar) == .lapsed,
                  let lapsed = issue.lapseDay(calendar: calendar),
                  let since = Self.days(from: lapsed, to: today, calendar: calendar) else { return false }
            return since < Rules.lapseDays
        }
    }

    /// The day of the newest journal entry, of one `kind` when given.
    func latestJournalDay(kind: String? = nil) -> String? {
        journal.filter { kind == nil || $0.kind == kind }.map(\.date).max()
    }

    /// The first journal day of the default view on `today`.
    static func journalStart(today: String, calendar: Calendar) -> String {
        day(today, adding: -Rules.journalDays, calendar: calendar) ?? today
    }

    /// The notebook as far as it counts on `today`: open complaints that haven't lapsed, complaints
    /// resolved within `Rules.resolvedShownDays`, agreements and decisions that haven't ended, the
    /// journal from `journalFrom` (default: `journalStart`), the week and preferences.
    func current(today: String, calendar: Calendar, journalFrom: String? = nil) -> CoachNotes {
        var notes = self
        notes.issues = issues.filter { $0.isInView(today: today, calendar: calendar) }
        notes.agreements = agreements.filter { !$0.hasEnded(today: today) }
        notes.decisions = decisions.filter { !$0.hasEnded(today: today) }
        let from = journalFrom ?? Self.journalStart(today: today, calendar: calendar)
        notes.journal = journal.filter { $0.date >= from }
        return notes
    }
}

nonisolated public extension CoachNotes.Issue {
    /// The day to ask about it again: `recheckOn`, else `Rules.defaultRecheckDays` after its last
    /// change (also when `recheckOn` isn't a real date).
    func recheckDay(calendar: Calendar) -> String {
        if let recheckOn, CoachNotes.date(fromDay: recheckOn, calendar: calendar) != nil { return recheckOn }
        let changed = CoachNotes.day(from: updatedAt, calendar: calendar)
        return CoachNotes.day(changed, adding: CoachNotes.Rules.defaultRecheckDays, calendar: calendar) ?? changed
    }

    /// The day an open complaint lapses if nobody confirms it; nil for a resolved one.
    func lapseDay(calendar: Calendar) -> String? {
        guard status != .resolved else { return nil }
        return CoachNotes.day(recheckDay(calendar: calendar), adding: CoachNotes.Rules.lapseDays, calendar: calendar)
    }

    func currency(today: String, calendar: Calendar) -> CoachNotes.IssueCurrency {
        guard status != .resolved else { return .resolved }
        if let lapse = lapseDay(calendar: calendar), today >= lapse { return .lapsed }
        return today >= recheckDay(calendar: calendar) ? .unconfirmed : .current
    }

    /// Shown by default on `today`: open and not lapsed, or resolved within
    /// `Rules.resolvedShownDays` (counted from `resolvedOn`, else from its last change).
    func isInView(today: String, calendar: Calendar) -> Bool {
        switch currency(today: today, calendar: calendar) {
        case .current, .unconfirmed: return true
        case .lapsed: return false
        case .resolved:
            var resolved = CoachNotes.day(from: updatedAt, calendar: calendar)
            if let resolvedOn, CoachNotes.date(fromDay: resolvedOn, calendar: calendar) != nil { resolved = resolvedOn }
            guard let hidden = CoachNotes.day(
                resolved, adding: CoachNotes.Rules.resolvedShownDays, calendar: calendar
            ) else { return true }
            return today < hidden
        }
    }
}

nonisolated public extension CoachNotes.Agreement {
    /// Its `until` day has passed.
    func hasEnded(today: String) -> Bool { until.map { $0 < today } ?? false }
}

nonisolated public extension CoachNotes.Decision {
    /// Its `until` day has passed.
    func hasEnded(today: String) -> Bool { until.map { $0 < today } ?? false }
}
