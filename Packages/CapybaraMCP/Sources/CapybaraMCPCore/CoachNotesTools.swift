import CapybaraTraining
import Foundation

/// Issue #662: the coach notebook (`CoachNotes`, format `capybara.notes`) as two tools. `coach_notes`
/// reads `Coach/coach-notes.json` of an athlete's folder; `update_coach_notes` changes single
/// entries, checks the result with the limits the app's page relies on (`CoachNotesValidator`) and
/// writes the file. It is the only writer: the app only reads the notebook.
public struct CoachNotesTools {
    /// The notebook's sections, as a change names them.
    public static let sections = ["issues", "agreements", "decisions", "week", "preferences"]

    public let folder: ExchangeFolder
    public let calendar: Calendar

    public init(folder: ExchangeFolder, calendar: Calendar = .current) {
        self.folder = folder
        self.calendar = calendar
    }

    var file: URL { InterchangeFolderLayout.coachNotesFile(in: folder.url) }

    // MARK: - Reading

    /// `coach_notes`: the notebook as it reads, or a note that there is none yet.
    public func read() throws(ExchangeError) -> JSONValue {
        guard let stored = try load() else {
            return .object([
                "exists": false,
                "hint": """
                    No notebook yet. When you learn something worth remembering (work week, complaints, \
                    agreements), propose the entry and save it with update_coach_notes after the athlete's yes.
                    """
            ])
        }
        guard stored.isOwn else {
            return .object(["exists": false, "hint": .string(Self.foreignMessage)])
        }
        do {
            var result = try JSONValue.decode(stored.notes.encoded(timeZone: calendar.timeZone))
            if stored.unreadableEntries > 0, case .object(var members) = result {
                members["unreadableEntries"] = .integer(stored.unreadableEntries)
                members["hint"] = .string(Self.unreadableMessage(stored.unreadableEntries))
                result = .object(members)
            }
            return result
        } catch {
            throw ExchangeError("Could not encode the notebook: \(error.localizedDescription)")
        }
    }

    /// The notebook file as it reads, and what stands in the way of changing it.
    struct Stored {
        var notes: CoachNotes
        /// False when the file names another athlete than the folder's; the app doesn't show it.
        var isOwn: Bool
        /// Entries in the file that the lenient reader left out; saving would delete them.
        var unreadableEntries: Int
    }

    static let foreignMessage = """
        Coach/coach-notes.json in this folder names another athlete (athleteId), so it is not shown and not \
        changed. Ask the athlete to move or delete that file; then a new notebook can start.
        """

    static func unreadableMessage(_ count: Int) -> String {
        """
        \(count) entries of Coach/coach-notes.json can't be read (a field is missing or an id repeats) and are \
        left out here. update_coach_notes refuses to save until the athlete has fixed or removed them in the file.
        """
    }

    /// The notebook in the folder; nil without one.
    func load() throws(ExchangeError) -> Stored? {
        guard FileManager.default.fileExists(atPath: file.path) else {
            if FileManager.default.fileExists(atPath: ExchangeFolder.iCloudPlaceholder(for: file).path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                throw ExchangeError(
                    "\(CoachNotes.fileName) is still in iCloud and is being downloaded. Try again in a moment."
                )
            }
            return nil
        }
        // Without a readable export nobody knows whose folder this is.
        let athlete = try folder.loadContext().profile.id
        do {
            let data = try Data(contentsOf: file)
            let notes = try CoachNotes.decode(data)
            return Stored(
                notes: notes, isOwn: notes.athleteId == nil || notes.athleteId == athlete,
                unreadableEntries: Self.entryCount(inFile: data) - Self.entryCount(in: notes)
            )
        } catch CoachNotes.ReadError.unsupported(let version) {
            throw ExchangeError("""
                \(CoachNotes.fileName) has format version \(version), newer than this extension \
                (\(MCPServer.version)) reads. Tell the athlete to install the extension waiting in the exchange \
                folder (Claude Desktop/capybara.mcpb).
                """)
        } catch {
            throw ExchangeError("""
                \(CoachNotes.fileName) in \(file.deletingLastPathComponent().path) is not a readable \
                capybara.notes file (\(error.localizedDescription)). It was left untouched.
                """)
        }
    }

    /// The entries the file holds: list items plus one each for a week and preferences.
    private static func entryCount(inFile data: Data) -> Int {
        guard let raw = try? JSONValue.decode(data) else { return 0 }
        var count = 0
        for section in ["issues", "agreements", "decisions"] {
            if case .array(let entries)? = raw[section] { count += entries.count }
        }
        for section in ["week", "preferences"] {
            if let value = raw[section], !value.isNull { count += 1 }
        }
        return count
    }

    private static func entryCount(in notes: CoachNotes) -> Int {
        notes.issues.count + notes.agreements.count + notes.decisions.count
            + (notes.week == nil ? 0 : 1) + (notes.preferences == nil ? 0 : 1)
    }

    // MARK: - Writing

    /// `update_coach_notes`: applies `changes` in order and saves the notebook when it keeps every
    /// limit. Entries that really changed get `now` as their `updatedAt`, which is what the app marks
    /// as "Changed".
    public func update(_ changes: JSONValue?, now: Date) throws(ExchangeError) -> JSONValue {
        guard case .array(let changes)? = changes, !changes.isEmpty else {
            throw ExchangeError("\"changes\" must list at least one change.")
        }
        let athlete = try folder.loadContext().profile.id
        let stored = try load()
        if let stored {
            guard stored.isOwn else { throw ExchangeError(Self.foreignMessage) }
            guard stored.unreadableEntries == 0 else {
                throw ExchangeError(Self.unreadableMessage(stored.unreadableEntries))
            }
        }
        var edit = CoachNotesEdit(
            original: stored?.notes ?? CoachNotes(updatedAt: now), now: now,
            today: ExchangeDates.day(now, calendar: calendar)
        )
        for change in changes {
            try edit.apply(change)
        }
        edit.settle()
        guard !edit.changed.isEmpty else {
            return .object(["saved": false, "reason": "Nothing changed: the notebook already says this."])
        }
        var notes = edit.notes
        notes.updatedAt = now
        notes.athleteId = athlete
        let problems = CoachNotesValidator.problems(in: notes, calendar: calendar)
        guard problems.isEmpty else {
            return .object([
                "saved": false,
                "reason": "The notebook would break its limits and was not saved. Fix every problem and send again.",
                "problems": .array(problems.map { JSONValue.string("\($0.path): \($0.message)") })
            ])
        }
        try write(notes)
        return .object([
            "saved": true,
            "changed": .array(edit.changed.map(JSONValue.string)),
            "next": "Capybara shows it under Coach notes once the file reached the iPhone."
        ])
    }

    private func write(_ notes: CoachNotes) throws(ExchangeError) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ExchangeError("The athlete's folder \(folder.url.path) doesn't exist, so nothing was saved.")
        }
        do {
            let data = try notes.encoded(timeZone: calendar.timeZone)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: file, options: .atomic)
        } catch {
            throw ExchangeError("Could not write \(CoachNotes.fileName): \(error.localizedDescription)")
        }
    }
}

// MARK: - One round of changes

/// The notebook while `update_coach_notes` applies its changes. `settle()` then compares the result
/// with the notebook as it was: only what really differs is listed in `changed` and keeps the new
/// `updatedAt`, so setting a value and setting it back marks nothing.
private struct CoachNotesEdit {
    let original: CoachNotes
    var notes: CoachNotes
    let now: Date
    /// `yyyy-MM-dd`, the default for a new decision's date and a complaint resolved without one.
    let today: String
    var changed: [String] = []

    init(original: CoachNotes, now: Date, today: String) {
        self.original = original
        self.notes = original
        self.now = now
        self.today = today
    }

    mutating func settle() {
        settle(\.issues, stamp: \.updatedAt, section: "issues")
        settle(\.agreements, stamp: \.updatedAt, section: "agreements")
        settle(\.decisions, stamp: \.updatedAt, section: "decisions")
        if var week = notes.week, let old = original.week {
            week.updatedAt = old.updatedAt
            if week == old { notes.week = old }
        }
        if notes.week != original.week { changed.append(notes.week == nil ? "week (removed)" : "week") }
        if var preferences = notes.preferences, let old = original.preferences {
            preferences.updatedAt = old.updatedAt
            if preferences == old { notes.preferences = old }
        }
        if notes.preferences != original.preferences {
            changed.append(notes.preferences == nil ? "preferences (removed)" : "preferences")
        }
    }

    private mutating func settle<Entry: Identifiable & Equatable>(
        _ list: WritableKeyPath<CoachNotes, [Entry]>, stamp: WritableKeyPath<Entry, Date>, section: String
    ) where Entry.ID == String {
        let before = original[keyPath: list]
        for index in notes[keyPath: list].indices {
            var entry = notes[keyPath: list][index]
            if let old = before.first(where: { $0.id == entry.id }) {
                entry[keyPath: stamp] = old[keyPath: stamp]
                if entry == old {
                    notes[keyPath: list][index] = old
                    continue
                }
            }
            changed.append("\(section) › \(entry.id)")
        }
        for old in before where !notes[keyPath: list].contains(where: { $0.id == old.id }) {
            changed.append("\(section) › \(old.id) (removed)")
        }
    }

    mutating func apply(_ change: JSONValue) throws(ExchangeError) {
        let sections = CoachNotesTools.sections
        guard let section = change["section"]?.stringValue, sections.contains(section) else {
            throw ExchangeError("Every change needs a \"section\": \(sections.joined(separator: ", ")).")
        }
        let remove = change["remove"]?.boolValue ?? false
        let fields = try CoachNotesFields(change["set"], section: section, remove: remove)
        switch section {
        case "issues":
            try issue(Self.entryID(change, section: section), fields, remove: remove)
        case "agreements":
            try agreement(Self.entryID(change, section: section), fields, remove: remove)
        case "decisions":
            try decision(Self.entryID(change, section: section), fields, remove: remove)
        case "week":
            try week(fields, remove: remove)
        default:
            try preferences(fields, remove: remove)
        }
    }

    private static func entryID(_ change: JSONValue, section: String) throws(ExchangeError) -> String {
        guard let id = change["id"]?.stringValue, CoachNotesValidator.isValidID(id) else {
            throw ExchangeError("""
                A change to \(section) needs an "id": lowercase letters, digits and hyphens, at most \
                \(CoachNotesValidator.Limits.idLength) characters (e.g. left-knee).
                """)
        }
        return id
    }

    // MARK: Lists

    private mutating func issue(_ id: String, _ fields: CoachNotesFields, remove: Bool) throws(ExchangeError) {
        if remove { return try self.remove(id, from: \.issues, section: "issues") }
        let existing = notes.issues.first { $0.id == id }
        var entry = existing ?? CoachNotes.Issue(id: id, title: "", status: .watch, summary: "", updatedAt: now)
        try fields.text("title", into: &entry.title)
        try fields.text("summary", into: &entry.summary)
        try fields.optionalText("since", into: &entry.since)
        try fields.optionalText("helps", into: &entry.helps)
        try fields.optionalText("check", into: &entry.check)
        try fields.optionalText("resolvedOn", into: &entry.resolvedOn)
        if let raw = fields.values["status"] {
            guard let status = raw.stringValue.flatMap(CoachNotes.IssueStatus.init(rawValue:)) else {
                throw ExchangeError("issues › \(id) › status must be limited, watch or resolved.")
            }
            entry.status = status
            // A resolved complaint carries its day; one that is open again loses it.
            if status == .resolved {
                entry.resolvedOn = entry.resolvedOn ?? today
            } else if fields.values["resolvedOn"] == nil {
                entry.resolvedOn = nil
            }
        }
        entry.updatedAt = now
        store(entry, in: \.issues)
    }

    private mutating func agreement(_ id: String, _ fields: CoachNotesFields, remove: Bool) throws(ExchangeError) {
        if remove { return try self.remove(id, from: \.agreements, section: "agreements") }
        let existing = notes.agreements.first { $0.id == id }
        var entry = existing ?? CoachNotes.Agreement(id: id, text: "", since: today, updatedAt: now)
        try fields.text("text", into: &entry.text)
        try fields.optionalText("since", into: &entry.since)
        entry.updatedAt = now
        store(entry, in: \.agreements)
    }

    private mutating func decision(_ id: String, _ fields: CoachNotesFields, remove: Bool) throws(ExchangeError) {
        if remove { return try self.remove(id, from: \.decisions, section: "decisions") }
        let existing = notes.decisions.first { $0.id == id }
        var entry = existing ?? CoachNotes.Decision(id: id, date: today, title: "", updatedAt: now)
        try fields.text("date", into: &entry.date)
        try fields.text("title", into: &entry.title)
        try fields.optionalText("reason", into: &entry.reason)
        entry.updatedAt = now
        store(entry, in: \.decisions)
    }

    private mutating func remove<Entry: Identifiable>(
        _ id: String, from list: WritableKeyPath<CoachNotes, [Entry]>, section: String
    ) throws(ExchangeError) where Entry.ID == String {
        guard let index = notes[keyPath: list].firstIndex(where: { $0.id == id }) else {
            throw ExchangeError("\(section) has no entry \"\(id)\", so nothing was removed.")
        }
        notes[keyPath: list].remove(at: index)
    }

    private mutating func store<Entry: Identifiable>(
        _ entry: Entry, in list: WritableKeyPath<CoachNotes, [Entry]>
    ) where Entry.ID == String {
        if let index = notes[keyPath: list].firstIndex(where: { $0.id == entry.id }) {
            notes[keyPath: list][index] = entry
        } else {
            notes[keyPath: list].append(entry)
        }
    }

    // MARK: Week and preferences

    private mutating func week(_ fields: CoachNotesFields, remove: Bool) throws(ExchangeError) {
        if remove {
            notes.week = nil
            return
        }
        var week = notes.week ?? CoachNotes.Week(days: [:], updatedAt: now)
        try fields.optionalText("note", into: &week.note)
        if let days = fields.values["days"] {
            try Self.merge(days, into: &week.days)
        }
        week.updatedAt = now
        // A week that says nothing is no week: the page would show an empty card.
        notes.week = week.days.isEmpty && week.note == nil ? nil : week
    }

    /// `{"tue": "office", "sat": null}`: the days given change, null takes a day out.
    private static func merge(
        _ value: JSONValue, into days: inout [String: CoachNotes.DayKind]
    ) throws(ExchangeError) {
        guard case .object(let members) = value else {
            throw ExchangeError("week › days must be an object such as {\"tue\": \"office\"}.")
        }
        let keys = CoachNotes.Week.dayKeys
        let kinds = CoachNotes.DayKind.allCases.map(\.rawValue).joined(separator: ", ")
        for (key, kind) in members {
            guard keys.contains(key) else {
                throw ExchangeError("week › days has no day \"\(key)\". Days: \(keys.joined(separator: ", ")).")
            }
            if kind.isNull {
                days[key] = nil
                continue
            }
            guard let parsed = kind.stringValue.flatMap(CoachNotes.DayKind.init(rawValue:)) else {
                throw ExchangeError("week › days › \(key) must be one of \(kinds).")
            }
            days[key] = parsed
        }
    }

    private mutating func preferences(_ fields: CoachNotesFields, remove: Bool) throws(ExchangeError) {
        if remove {
            notes.preferences = nil
            return
        }
        var preferences = notes.preferences ?? CoachNotes.Preferences(updatedAt: now)
        try fields.list("likes", into: &preferences.likes)
        try fields.list("avoids", into: &preferences.avoids)
        preferences.updatedAt = now
        notes.preferences = preferences.isEmpty ? nil : preferences
    }
}

/// The `set` of one change: only fields its section has, read by type.
private struct CoachNotesFields {
    static let allowed: [String: [String]] = [
        "issues": ["title", "status", "summary", "since", "helps", "check", "resolvedOn"],
        "agreements": ["text", "since"],
        "decisions": ["date", "title", "reason"],
        "week": ["days", "note"],
        "preferences": ["likes", "avoids"]
    ]

    let section: String
    let values: [String: JSONValue]

    init(_ value: JSONValue?, section: String, remove: Bool) throws(ExchangeError) {
        self.section = section
        if remove {
            values = [:]
            return
        }
        guard case .object(let members)? = value, !members.isEmpty else {
            throw ExchangeError(
                "A change to \(section) needs \"set\" (an object with the fields to change) or \"remove\": true."
            )
        }
        let allowed = Self.allowed[section] ?? []
        let unknown = members.keys.filter { !allowed.contains($0) }.sorted()
        guard unknown.isEmpty else {
            throw ExchangeError("""
                \(section) has no field \(unknown.joined(separator: ", ")). Fields: \
                \(allowed.joined(separator: ", ")).
                """)
        }
        values = members
    }

    /// Sets `target` when the field is given; it can't be cleared.
    func text(_ key: String, into target: inout String) throws(ExchangeError) {
        guard let value = values[key] else { return }
        guard let text = value.stringValue else {
            throw ExchangeError("\(section) › \(key) must be a text.")
        }
        target = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sets `target` when the field is given; null or an empty text clears it.
    func optionalText(_ key: String, into target: inout String?) throws(ExchangeError) {
        guard let value = values[key] else { return }
        if value.isNull {
            target = nil
            return
        }
        guard let text = value.stringValue else {
            throw ExchangeError("\(section) › \(key) must be a text or null.")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        target = trimmed.isEmpty ? nil : trimmed
    }

    /// Replaces `target` with the list given.
    func list(_ key: String, into target: inout [String]) throws(ExchangeError) {
        guard let value = values[key] else { return }
        guard case .array(let items) = value else {
            throw ExchangeError("\(section) › \(key) must be a list of texts.")
        }
        var texts: [String] = []
        for item in items {
            guard let text = item.stringValue else {
                throw ExchangeError("\(section) › \(key) must be a list of texts.")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { texts.append(trimmed) }
        }
        target = texts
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
                — complaints (issues), the usual work week, standing agreements, decisions from reviews and \
                exercise preferences. Read it at the start of every conversation. The app shows the same file \
                as "Coach notes".
                """,
            inputSchema: schema([:])
        ),
        Tool(
            name: "update_coach_notes",
            description: """
                Changes single entries of the coach notebook and saves it (Coach/coach-notes.json in the \
                athlete's folder); only after the athlete said yes. Each change names a section and what to \
                set; only the fields given change, null clears an optional field. Texts are one line, in \
                English. issues (id; title ≤ 40, status limited/watch/resolved, summary ≤ 200, since, helps \
                ≤ 120, check ≤ 80, resolvedOn; at most 5 open, 12 in all), agreements (id; text ≤ 160, since; \
                at most 8), decisions (id; date, title ≤ 100, reason ≤ 200; at most 40), week (days: mon…sun → \
                office/home/free/other, note ≤ 160), preferences (likes, avoids: whole lists, at most 8 \
                entries of ≤ 40). ids are short lowercase keys (left-knee); days are yyyy-MM-dd. Every broken \
                limit comes back at once and nothing is saved.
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
                            "id": property("string", "The entry's id (issues, agreements, decisions)."),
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
