import CapybaraTraining
import Foundation

// MARK: - Reading

extension CoachNotesTools {
    /// `coach_notes`: the notebook as far as it counts on `now`'s day, or a note that there is none
    /// yet. Issue #1073: lapsed and long-resolved complaints, ended agreements and decisions and
    /// journal entries older than `Rules.journalDays` stay out (counted under `archived`) unless
    /// `archive` is true; `from` (yyyy-MM-dd) reaches further back in the journal. Each entry
    /// carries its age in days, each complaint its state.
    public func read(_ arguments: JSONValue = .object([:]), now: Date) throws(ExchangeError) -> JSONValue {
        let showsArchive = arguments["archive"]?.boolValue ?? false
        var journalFrom: String?
        if let from = arguments["from"], !from.isNull {
            guard let day = from.stringValue, CoachNotes.date(fromDay: day, calendar: calendar) != nil else {
                throw ExchangeError("\"from\" must be a day written yyyy-MM-dd.")
            }
            journalFrom = day
        }
        guard let stored = try load() else {
            return .object([
                "exists": false,
                "hint": """
                    No notebook yet. When you learn something worth remembering (work week, complaints, \
                    agreements, how a session or week went), save it with update_coach_notes: what the \
                    athlete tells you about a session, a week or how they feel right away in the journal, \
                    lasting entries after their yes.
                    """
            ])
        }
        guard stored.isOwn else {
            return .object(["exists": false, "hint": .string(Self.foreignMessage)])
        }
        let today = ExchangeDates.day(now, calendar: calendar)
        let all = stored.notes
        var shown = showsArchive ? all : all.current(today: today, calendar: calendar, journalFrom: journalFrom)
        // Issue #1062: decisions noted but not in the plan yet come first, so they aren't missed.
        shown.decisions = shown.decisions.filter(\.isOpenInPlan) + shown.decisions.filter { !$0.isOpenInPlan }
        shown.journal = shown.journalNewestFirst
        let encoded: JSONValue
        do {
            encoded = try JSONValue.decode(shown.encoded(timeZone: calendar.timeZone))
        } catch {
            throw ExchangeError("Could not encode the notebook: \(error.localizedDescription)")
        }
        guard case .object(var members) = encoded else { return encoded }
        annotate(&members, notes: shown, today: today)
        members["today"] = .string(today)
        if !showsArchive {
            members["journalFrom"] = .string(
                journalFrom ?? CoachNotes.journalStart(today: today, calendar: calendar)
            )
            let archived = Self.archivedCounts(all: all, shown: shown)
            if !archived.isEmpty { members["archived"] = .object(archived.mapValues { .integer($0) }) }
        }
        if stored.unreadableEntries > 0 {
            members["unreadableEntries"] = .integer(stored.unreadableEntries)
        }
        let hints = readingHints(all: all, today: today, stored: stored, showsArchive: showsArchive)
        if !hints.isEmpty { members["hint"] = .string(hints.joined(separator: " ")) }
        return .object(members)
    }

    /// Adds `ageDays` to every entry (days since its last change; a journal entry's since its day)
    /// and `state` and `recheckDay` to every complaint.
    fileprivate func annotate(_ members: inout [String: JSONValue], notes: CoachNotes, today: String) {
        func age(_ stamp: Date) -> JSONValue {
            .integer(CoachNotes.days(from: ExchangeDates.day(stamp, calendar: calendar), to: today, calendar: calendar))
        }
        func annotateList<Entry: Identifiable>(
            _ key: String, _ entries: [Entry], extra: (Entry) -> [String: JSONValue]
        ) where Entry.ID == String {
            guard case .array(let items)? = members[key] else { return }
            let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            members[key] = .array(items.map { item in
                guard case .object(var fields) = item, let id = fields["id"]?.stringValue,
                      let entry = byID[id] else { return item }
                fields.merge(extra(entry)) { _, new in new }
                return .object(fields)
            })
        }
        annotateList("issues", notes.issues) { issue in
            var extra: [String: JSONValue] = [
                "ageDays": age(issue.updatedAt),
                "state": .string(issue.currency(today: today, calendar: calendar).rawValue)
            ]
            if issue.status != .resolved { extra["recheckDay"] = .string(issue.recheckDay(calendar: calendar)) }
            return extra
        }
        annotateList("agreements", notes.agreements) { agreement in
            var extra: [String: JSONValue] = ["ageDays": age(agreement.updatedAt)]
            if agreement.hasEnded(today: today) { extra["ended"] = true }
            return extra
        }
        annotateList("decisions", notes.decisions) { decision in
            var extra: [String: JSONValue] = ["ageDays": age(decision.updatedAt)]
            if decision.hasEnded(today: today) { extra["ended"] = true }
            return extra
        }
        annotateList("journal", notes.journal) { entry in
            ["ageDays": .integer(CoachNotes.days(from: entry.date, to: today, calendar: calendar))]
        }
        for key in ["week", "preferences"] {
            guard case .object(var fields)? = members[key],
                  let stamp = (key == "week" ? notes.week?.updatedAt : notes.preferences?.updatedAt) else { continue }
            fields["ageDays"] = age(stamp)
            members[key] = .object(fields)
        }
    }

    /// How many entries of each list the default view leaves out.
    fileprivate static func archivedCounts(all: CoachNotes, shown: CoachNotes) -> [String: Int] {
        let counts = [
            "issues": all.issues.count - shown.issues.count,
            "agreements": all.agreements.count - shown.agreements.count,
            "decisions": all.decisions.count - shown.decisions.count,
            "journal": all.journal.count - shown.journal.count
        ]
        return counts.filter { $0.value > 0 }
    }

    /// Issue #1073: what to make of the notebook on `today`, worked out here so Claude doesn't have
    /// to: complaints to ask about, ones that just lapsed, the archive, a file close to its limit.
    fileprivate func readingHints(all: CoachNotes, today: String, stored: Stored, showsArchive: Bool) -> [String] {
        var hints: [String] = []
        let unconfirmed = all.unconfirmedIssues(today: today, calendar: calendar)
        if !unconfirmed.isEmpty {
            let names = unconfirmed.map { "\($0.id) (recheck day \($0.recheckDay(calendar: calendar)))" }
            hints.append("""
                Unconfirmed complaints: \(names.joined(separator: ", ")). Their recheck day has come, so they are \
                questions, not restrictions: ask the athlete how it is now, then save a new recheckOn or resolve \
                them. Until then, don't hold training back for them.
                """)
        }
        let lapsed = all.recentlyLapsedIssues(today: today, calendar: calendar)
        if !lapsed.isEmpty {
            hints.append("""
                Lapsed without a recheck and no longer counted: \(lapsed.map(\.id).joined(separator: ", ")). If one \
                still matters, ask once and save it again; otherwise resolve it.
                """)
        }
        if stored.unreadableEntries > 0 {
            hints.append(Self.unreadableMessage(stored.unreadableEntries))
        }
        if stored.bytes > FileLimits.coachNotesBytes * 3 / 4 {
            hints.append("""
                The notebook file is \(stored.bytes / 1024) KB of the \(FileLimits.coachNotesBytes / 1024) KB the app \
                reads. Remove old journal entries (coach_notes with archive: true lists them).
                """)
        }
        if !showsArchive {
            hints.append("""
                Only what counts today is shown; archive: true shows everything, from: yyyy-MM-dd older journal days.
                """)
        }
        return hints
    }
}

// MARK: - Definitions

extension CapybaraTools {
    /// `coach_notes` and `update_coach_notes` (issue #662).
    static let notebookTools: [Tool] = [
        Tool(
            name: "coach_notes",
            description: """
                The coach notebook (capybara.notes): what to remember about the athlete between conversations \
                — complaints (issues), the usual work week, standing agreements, decisions from reviews, \
                exercise preferences and the coach's journal (dated notes on sessions, weeks, how the athlete \
                feels, pain, missed or moved sessions and why). Read it at the start of every conversation. \
                It shows only what counts today: each entry has ageDays, each complaint a state (current; \
                unconfirmed = its recheck day has come, ask before planning around it; lapsed ones and \
                complaints resolved over 4 weeks ago, ended agreements and decisions and journal entries older \
                than 8 weeks are counted under archived). archive: true shows everything, from: yyyy-MM-dd \
                older journal days. The app shows the same file as "Coach notes".
                """,
            inputSchema: schema([
                "archive": property("boolean", "Show the whole notebook, archive included."),
                "from": property("string", "First journal day to show (yyyy-MM-dd); default 8 weeks back.")
            ])
        ),
        Tool(
            name: "update_coach_notes",
            description: """
                Changes single entries of the coach notebook and saves it (Coach/coach-notes.json in the \
                athlete's folder): journal entries right away (then say in one sentence what you noted), \
                lasting entries (issues, agreements, decisions, week, preferences) after the athlete's yes. \
                Each change names a section and puts the fields under "set", the journal's too \
                ({"section": "journal", "set": {"kind": "session", "text": "…", "dayId": "…"}}); only the \
                fields given change, null clears an optional field. Texts in English, as long \
                as they need to be. issues (id; title, status limited/watch/resolved, summary, since, helps, \
                check, recheckOn: the day to ask again, tomorrow to 8 weeks ahead, default 4 weeks after the \
                change; any change to an open complaint confirms it, and once its recheckOn has come it \
                needs a new one or null; \
                resolvedOn), agreements (id; text, since, until: last day it holds), decisions (id; date, \
                title, reason, inPlan: false while a decision that changes the plan is only noted, true once a \
                saved plan carries it; until: last day it holds, e.g. the block's end; limit: what the code checks \
                plans and sessions against, {templateId, maxWatts} for a ride workout or {exerciseId, maxKg \
                and/or maxRPE} for an exercise), week (days: mon…sun → \
                office/home/free/other, note), preferences (likes, avoids: whole lists), journal (id optional, \
                made from the day; date (default today, not ahead), kind (a key such as session, week, \
                wellbeing, pain, missed, moved), text, dayId (a training day's id), issueId, values: figures \
                such as {"pain": 2}). Short-lived context goes into the journal, lasting rules into the other \
                sections. ids are short lowercase keys (left-knee); days are yyyy-MM-dd. An archived entry \
                (resolved, ended) keeps its id: a new complaint or agreement takes a new one. The first \
                problem comes back and nothing is saved.
                """,
            inputSchema: schema([
                "changes": .object([
                    "type": "array",
                    "description": "The changes, applied in order.",
                    "items": .object([
                        "type": "object",
                        "properties": .object([
                            "section": .object([
                                "type": "string",
                                "enum": .array(CoachNotesTools.sections.map(JSONValue.string))
                            ]),
                            "id": property(
                                "string",
                                "The entry's id (issues, agreements, decisions, journal); "
                                    + "needed to change or remove an entry."
                            ),
                            "set": .object([
                                "type": "object",
                                "description": "The fields to set; a new id creates the entry."
                            ]),
                            "remove": property(
                                "boolean", "Remove the entry (or the whole week or preferences) instead."
                            )
                        ]),
                        "required": ["section"]
                    ])
                ])
            ], required: ["changes"])
        )
    ]
}
