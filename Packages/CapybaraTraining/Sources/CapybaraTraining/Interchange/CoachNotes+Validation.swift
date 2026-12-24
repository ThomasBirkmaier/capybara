import Foundation

/// The rules a coach notebook has to keep (issue #662), shared by the Claude Desktop extension
/// (before it writes the file) and the app's tests. Since issue #1073 texts have no length limit of
/// their own and sections no small count limit: what matters for the page is shown shortened and
/// old entries stop counting by themselves (`CoachNotes+Currency`). The ceilings left are technical,
/// against a broken or runaway file; the real bound is the file size the app reads
/// (`FileLimits.coachNotesBytes`), which the extension checks before it writes.
nonisolated public enum CoachNotesValidator {
    nonisolated public enum Limits {
        /// Characters in any one text.
        public static let text = 20_000
        public static let issues = 200
        public static let agreements = 200
        public static let decisions = 1_000
        public static let journal = 10_000
        public static let preferencesPerList = 100
        /// Figures in one journal entry.
        public static let journalValues = 20
        public static let idLength = 40
    }

    /// One broken rule: where (`issues › left-knee › summary`) and what to do about it.
    nonisolated public struct Problem: Equatable, Sendable {
        public var path: String
        public var message: String

        public init(path: String, message: String) {
            self.path = path
            self.message = message
        }
    }

    /// Every broken rule in `notes`; empty when the notebook may be written.
    public static func problems(in notes: CoachNotes, calendar: Calendar = .current) -> [Problem] {
        var check = Check(calendar: calendar)
        check.issues(notes.issues)
        if let week = notes.week {
            check.text(week.note, path: "week › note", required: false)
        }
        check.agreements(notes.agreements)
        check.decisions(notes.decisions)
        if let preferences = notes.preferences {
            check.preferences(preferences.likes, path: "preferences › likes")
            check.preferences(preferences.avoids, path: "preferences › avoids")
        }
        check.journal(notes.journal)
        return check.problems
    }

    /// A valid entry id: lowercase letters, digits and hyphens, at most `Limits.idLength` long.
    public static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= Limits.idLength else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
                || scalar == "-"
        }
    }

    nonisolated private struct Check {
        let calendar: Calendar
        var problems: [Problem] = []

        mutating func add(_ path: String, _ message: String) {
            problems.append(Problem(path: path, message: message))
        }

        /// `oneLine` for titles and list entries, which the page shows as one heading or chip.
        mutating func text(_ value: String?, path: String, required: Bool, oneLine: Bool = false) {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if required { add(path, "Must not be empty.") }
                return
            }
            if trimmed.count > Limits.text {
                add(path, "Longer than \(Limits.text) characters: split it or move the detail to the journal.")
            }
            if oneLine, trimmed.contains(where: \.isNewline) {
                add(path, "A title is one line, no line breaks.")
            }
        }

        mutating func key(_ value: String?, path: String) {
            guard let value else { return }
            if !CoachNotesValidator.isValidID(value) {
                add(path, "Lowercase letters, digits and hyphens, at most \(Limits.idLength) long.")
            }
        }

        mutating func day(_ value: String?, path: String, required: Bool) {
            guard let value else {
                if required { add(path, "A date is needed (yyyy-MM-dd).") }
                return
            }
            if CoachNotes.date(fromDay: value, calendar: calendar) == nil {
                add(path, "Not a calendar day: \"\(value)\". Write it as yyyy-MM-dd.")
            }
        }

        mutating func ids(_ ids: [String], section: String) {
            var seen: Set<String> = []
            for id in ids {
                if !CoachNotesValidator.isValidID(id) {
                    add(
                        "\(section) › \(id)",
                        "Ids are lowercase letters, digits and hyphens, at most \(Limits.idLength) long."
                    )
                }
                if !seen.insert(id).inserted {
                    add("\(section) › \(id)", "This id is used twice in \(section).")
                }
            }
        }

        mutating func issues(_ issues: [CoachNotes.Issue]) {
            ids(issues.map(\.id), section: "issues")
            if issues.count > Limits.issues {
                add("issues", "More than \(Limits.issues) entries. Remove the oldest resolved ones.")
            }
            for issue in issues {
                let path = "issues › \(issue.id)"
                text(issue.title, path: "\(path) › title", required: true, oneLine: true)
                text(issue.summary, path: "\(path) › summary", required: true)
                text(issue.helps, path: "\(path) › helps", required: false)
                text(issue.check, path: "\(path) › check", required: false)
                day(issue.since, path: "\(path) › since", required: false)
                day(issue.recheckOn, path: "\(path) › recheckOn", required: false)
                day(issue.resolvedOn, path: "\(path) › resolvedOn", required: issue.status == .resolved)
                if issue.status != .resolved, issue.resolvedOn != nil {
                    add("\(path) › resolvedOn", "Only a resolved complaint has a resolvedOn date.")
                }
                if issue.status == .resolved, issue.recheckOn != nil {
                    add("\(path) › recheckOn", "Only an open complaint has a recheck day.")
                }
            }
        }

        mutating func agreements(_ agreements: [CoachNotes.Agreement]) {
            ids(agreements.map(\.id), section: "agreements")
            if agreements.count > Limits.agreements {
                add("agreements", "More than \(Limits.agreements) agreements. Remove ones that no longer hold.")
            }
            for agreement in agreements {
                let path = "agreements › \(agreement.id)"
                text(agreement.text, path: "\(path) › text", required: true)
                day(agreement.since, path: "\(path) › since", required: false)
                day(agreement.until, path: "\(path) › until", required: false)
            }
        }

        mutating func decisions(_ decisions: [CoachNotes.Decision]) {
            ids(decisions.map(\.id), section: "decisions")
            if decisions.count > Limits.decisions {
                add("decisions", "More than \(Limits.decisions) decisions. Remove the oldest.")
            }
            for decision in decisions {
                let path = "decisions › \(decision.id)"
                text(decision.title, path: "\(path) › title", required: true, oneLine: true)
                text(decision.reason, path: "\(path) › reason", required: false)
                day(decision.date, path: "\(path) › date", required: true)
                day(decision.until, path: "\(path) › until", required: false)
                if let limit = decision.limit { self.limit(limit, path: "\(path) › limit") }
            }
        }

        /// A limit names one workout or one exercise and caps it with what fits it.
        mutating func limit(_ limit: CoachNotes.Limit, path: String) {
            let ride = !(limit.templateId ?? "").isEmpty
            guard ride != (limit.exerciseId != nil) else {
                return add(path, "Name either a ride workout (templateId) or an exercise (exerciseId).")
            }
            if ride {
                guard let watts = limit.maxWatts, (1...2_000).contains(watts) else {
                    return add(path, "A ride workout's limit needs maxWatts between 1 and 2000.")
                }
                if limit.maxKg != nil || limit.maxRPE != nil { add(path, "A ride workout takes only maxWatts.") }
                return
            }
            if limit.maxWatts != nil { add(path, "An exercise takes maxKg or maxRPE, not maxWatts.") }
            guard limit.maxKg != nil || limit.maxRPE != nil else {
                return add(path, "An exercise's limit needs maxKg or maxRPE.")
            }
            if let kg = limit.maxKg, !(kg > 0 && kg <= 1_000) { add(path, "maxKg must lie above 0 and at most 1000.") }
            if let rpe = limit.maxRPE, !(6...10).contains(rpe) { add(path, "maxRPE must lie between 6 and 10.") }
        }

        mutating func preferences(_ entries: [String], path: String) {
            if entries.count > Limits.preferencesPerList {
                add(path, "More than \(Limits.preferencesPerList) entries.")
            }
            var seen: Set<String> = []
            for entry in entries {
                text(entry, path: "\(path) › \(entry)", required: true, oneLine: true)
                if !seen.insert(entry.lowercased()).inserted {
                    add("\(path) › \(entry)", "Listed twice.")
                }
            }
        }

        /// Issue #1073: the coach's journal.
        mutating func journal(_ entries: [CoachNotes.JournalEntry]) {
            ids(entries.map(\.id), section: "journal")
            if entries.count > Limits.journal {
                add("journal", "More than \(Limits.journal) entries. Remove the oldest.")
            }
            for entry in entries {
                let path = "journal › \(entry.id)"
                day(entry.date, path: "\(path) › date", required: true)
                key(entry.kind, path: "\(path) › kind")
                key(entry.issueId, path: "\(path) › issueId")
                text(entry.text, path: "\(path) › text", required: true)
                if let dayId = entry.dayId, dayId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    add("\(path) › dayId", "Must not be empty; leave it out instead.")
                }
                let values = entry.values ?? [:]
                if values.count > Limits.journalValues {
                    add("\(path) › values", "More than \(Limits.journalValues) figures.")
                }
                for (name, value) in values.sorted(by: { $0.key < $1.key }) {
                    key(name, path: "\(path) › values › \(name)")
                    if !value.isFinite { add("\(path) › values › \(name)", "Must be a number.") }
                }
            }
        }
    }
}

// MARK: - Reading (issue #892, review L28)

nonisolated public extension CoachNotes {
    /// The notebook as the page shows it: every list cut to its ceiling and every text to
    /// `Limits.text`. The extension never writes more, but the app reads whatever file lies in the
    /// folder, and a hand-made one with millions of entries or a megabyte of text mustn't hang the
    /// page.
    func boundedForDisplay() -> CoachNotes {
        typealias Limits = CoachNotesValidator.Limits
        func cut(_ text: String) -> String { text.count > Limits.text ? String(text.prefix(Limits.text)) : text }
        var notes = self
        notes.issues = issues.prefix(Limits.issues).map { issue in
            var issue = issue
            issue.title = cut(issue.title)
            issue.summary = cut(issue.summary)
            issue.helps = issue.helps.map(cut)
            issue.check = issue.check.map(cut)
            return issue
        }
        if var week = week {
            week.note = week.note.map(cut)
            let days = week.days.sorted { $0.key < $1.key }.prefix(Self.weekDayLimit)
            week.days = Dictionary(uniqueKeysWithValues: days.map { ($0.key, $0.value) })
            notes.week = week
        }
        notes.agreements = agreements.prefix(Limits.agreements).map { agreement in
            var agreement = agreement
            agreement.text = cut(agreement.text)
            return agreement
        }
        notes.decisions = decisions.prefix(Limits.decisions).map { decision in
            var decision = decision
            decision.title = cut(decision.title)
            decision.reason = decision.reason.map(cut)
            return decision
        }
        if var preferences = preferences {
            preferences.likes = preferences.likes.prefix(Limits.preferencesPerList).map(cut)
            preferences.avoids = preferences.avoids.prefix(Limits.preferencesPerList).map(cut)
            notes.preferences = preferences
        }
        // The journal grows at its end: keep the newest.
        notes.journal = journal.suffix(Limits.journal).map { entry in
            var entry = entry
            entry.text = cut(entry.text)
            if let values = entry.values, values.count > Limits.journalValues {
                let kept = values.sorted { $0.key < $1.key }.prefix(Limits.journalValues)
                entry.values = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            return entry
        }
        return notes
    }

    /// Days of the week plan shown at most: a fortnight.
    static let weekDayLimit = 14
}
