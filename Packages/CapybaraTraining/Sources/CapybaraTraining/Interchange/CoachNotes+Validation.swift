import Foundation

/// The rules a coach notebook has to keep (issue #662), shared by the Claude Desktop extension
/// (before it writes the file) and the app's tests. The limits are what keeps the page readable:
/// every text fits its place on the card, and the file stays around 2 KB of live content.
nonisolated public enum CoachNotesValidator {
    nonisolated public enum Limits {
        public static let openIssues = 5
        public static let issues = 12
        public static let agreements = 8
        public static let decisions = 40
        public static let preferencesPerList = 8
        public static let idLength = 40
        public static let issueTitle = 40
        public static let issueSummary = 200
        public static let issueHelps = 120
        public static let issueCheck = 80
        public static let weekNote = 160
        public static let agreementText = 160
        public static let decisionTitle = 100
        public static let decisionReason = 200
        public static let preference = 40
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
            check.text(week.note, path: "week › note", limit: Limits.weekNote, required: false)
        }
        check.agreements(notes.agreements)
        check.decisions(notes.decisions)
        if let preferences = notes.preferences {
            check.preferences(preferences.likes, path: "preferences › likes")
            check.preferences(preferences.avoids, path: "preferences › avoids")
        }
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

        mutating func text(_ value: String?, path: String, limit: Int, required: Bool) {
            let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if required { add(path, "Must not be empty.") }
                return
            }
            if trimmed.count > limit {
                add(path, "Too long (\(trimmed.count) characters, at most \(limit)). Shorten it.")
            }
            if trimmed.contains(where: \.isNewline) {
                add(path, "One line only, no line breaks.")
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
                add("issues", "At most \(Limits.issues) entries. Remove the oldest resolved ones.")
            }
            let open = issues.count { $0.status != .resolved }
            if open > Limits.openIssues {
                add("issues", "At most \(Limits.openIssues) open complaints. Resolve or merge some.")
            }
            for issue in issues {
                let path = "issues › \(issue.id)"
                text(issue.title, path: "\(path) › title", limit: Limits.issueTitle, required: true)
                text(issue.summary, path: "\(path) › summary", limit: Limits.issueSummary, required: true)
                text(issue.helps, path: "\(path) › helps", limit: Limits.issueHelps, required: false)
                text(issue.check, path: "\(path) › check", limit: Limits.issueCheck, required: false)
                day(issue.since, path: "\(path) › since", required: false)
                day(issue.resolvedOn, path: "\(path) › resolvedOn", required: issue.status == .resolved)
                if issue.status != .resolved, issue.resolvedOn != nil {
                    add("\(path) › resolvedOn", "Only a resolved complaint has a resolvedOn date.")
                }
            }
        }

        mutating func agreements(_ agreements: [CoachNotes.Agreement]) {
            ids(agreements.map(\.id), section: "agreements")
            if agreements.count > Limits.agreements {
                add("agreements", "At most \(Limits.agreements) agreements. Remove ones that no longer hold.")
            }
            for agreement in agreements {
                let path = "agreements › \(agreement.id)"
                text(agreement.text, path: "\(path) › text", limit: Limits.agreementText, required: true)
                day(agreement.since, path: "\(path) › since", required: false)
            }
        }

        mutating func decisions(_ decisions: [CoachNotes.Decision]) {
            ids(decisions.map(\.id), section: "decisions")
            if decisions.count > Limits.decisions {
                add("decisions", "At most \(Limits.decisions) decisions. Remove the oldest.")
            }
            for decision in decisions {
                let path = "decisions › \(decision.id)"
                text(decision.title, path: "\(path) › title", limit: Limits.decisionTitle, required: true)
                text(decision.reason, path: "\(path) › reason", limit: Limits.decisionReason, required: false)
                day(decision.date, path: "\(path) › date", required: true)
            }
        }

        mutating func preferences(_ entries: [String], path: String) {
            if entries.count > Limits.preferencesPerList {
                add(path, "At most \(Limits.preferencesPerList) entries.")
            }
            var seen: Set<String> = []
            for entry in entries {
                text(entry, path: "\(path) › \(entry)", limit: Limits.preference, required: true)
                if !seen.insert(entry.lowercased()).inserted {
                    add("\(path) › \(entry)", "Listed twice.")
                }
            }
        }
    }
}

// MARK: - Reading (issue #892, review L28)

nonisolated public extension CoachNotes {
    /// The notebook as the page shows it: every list cut to the length the extension writes it
    /// within, and every text to its limit. The extension never writes more, but the app reads
    /// whatever file lies in the folder, and a hand-made one with thousands of entries or a
    /// megabyte of text mustn't hang the page.
    func boundedForDisplay() -> CoachNotes {
        typealias Limits = CoachNotesValidator.Limits
        func cut(_ text: String, _ limit: Int) -> String { text.count > limit ? String(text.prefix(limit)) : text }
        var notes = self
        notes.issues = issues.prefix(Limits.issues).map { issue in
            var issue = issue
            issue.title = cut(issue.title, Limits.issueTitle)
            issue.summary = cut(issue.summary, Limits.issueSummary)
            issue.helps = issue.helps.map { cut($0, Limits.issueHelps) }
            issue.check = issue.check.map { cut($0, Limits.issueCheck) }
            return issue
        }
        if var week = week {
            week.note = week.note.map { cut($0, Limits.weekNote) }
            let days = week.days.sorted { $0.key < $1.key }.prefix(Self.weekDayLimit)
            week.days = Dictionary(uniqueKeysWithValues: days.map { ($0.key, $0.value) })
            notes.week = week
        }
        notes.agreements = agreements.prefix(Limits.agreements).map { agreement in
            var agreement = agreement
            agreement.text = cut(agreement.text, Limits.agreementText)
            return agreement
        }
        notes.decisions = decisions.prefix(Limits.decisions).map { decision in
            var decision = decision
            decision.title = cut(decision.title, Limits.decisionTitle)
            decision.reason = decision.reason.map { cut($0, Limits.decisionReason) }
            return decision
        }
        if var preferences = preferences {
            preferences.likes = preferences.likes.prefix(Limits.preferencesPerList).map { cut($0, Limits.preference) }
            preferences.avoids = preferences.avoids.prefix(Limits.preferencesPerList).map { cut($0, Limits.preference) }
            notes.preferences = preferences
        }
        return notes
    }

    /// Days of the week plan shown at most: a fortnight.
    static let weekDayLimit = 14
}
