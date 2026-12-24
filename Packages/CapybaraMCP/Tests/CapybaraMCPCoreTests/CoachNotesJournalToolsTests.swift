import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #1073: the journal, recheck days and what `coach_notes` shows on a given day.
@Suite("Coach notebook journal and expiry (#1073)")
struct CoachNotesJournalToolsTests {

    private func notesFile(in folder: URL) -> URL {
        folder.appending(path: "Coach/coach-notes.json")
    }

    private func stored(in folder: URL) throws -> CoachNotes {
        try CoachNotes.decode(Data(contentsOf: notesFile(in: folder)))
    }

    private func update(_ tools: CapybaraTools, _ changes: JSONValue) throws -> JSONValue {
        try tools.call("update_coach_notes", arguments: ["changes": changes])
    }

    private func write(_ notes: CoachNotes, in folder: URL) throws {
        let file = notesFile(in: folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try notes.encoded(timeZone: ExchangeFixture.calendar.timeZone).write(to: file)
    }

    /// A day as noon in the fixture's calendar.
    private func stamp(_ day: String) -> Date {
        let date = CoachNotes.date(fromDay: day, calendar: ExchangeFixture.calendar) ?? ExchangeFixture.now
        return date.addingTimeInterval(12 * 3_600)
    }

    private func ids(_ value: JSONValue?) -> [String] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap { $0["id"]?.stringValue }
    }

    /// The fixture's today is 2026-11-05. Mixed entries: some count, some are archive.
    private func mixedNotebook() -> CoachNotes {
        CoachNotes(
            updatedAt: stamp("2026-11-04"),
            issues: [
                CoachNotes.Issue(id: "knee", title: "Knee", status: .limited, summary: "RPE 7.",
                                 recheckOn: "2026-11-20", updatedAt: stamp("2026-11-01")),
                CoachNotes.Issue(id: "shoulder", title: "Shoulder", status: .watch, summary: "Fine.",
                                 recheckOn: "2026-11-01", updatedAt: stamp("2026-10-01")),
                CoachNotes.Issue(id: "back", title: "Back", status: .limited, summary: "Old.",
                                 recheckOn: "2026-10-01", updatedAt: stamp("2026-09-01")),
                CoachNotes.Issue(id: "hip", title: "Hip", status: .watch, summary: "Older.",
                                 recheckOn: "2026-08-01", updatedAt: stamp("2026-07-01")),
                CoachNotes.Issue(id: "wrist", title: "Wrist", status: .resolved, summary: "Gone.",
                                 resolvedOn: "2026-10-01", updatedAt: stamp("2026-10-01")),
                CoachNotes.Issue(id: "elbow", title: "Elbow", status: .resolved, summary: "Gone lately.",
                                 resolvedOn: "2026-10-20", updatedAt: stamp("2026-10-20"))
            ],
            agreements: [
                CoachNotes.Agreement(id: "sixty", text: "60 minutes.", updatedAt: stamp("2026-10-01")),
                CoachNotes.Agreement(id: "october", text: "No long rides.", until: "2026-10-31", updatedAt: stamp("2026-10-01"))
            ],
            decisions: [
                CoachNotes.Decision(id: "bike", date: "2026-10-01", title: "Bike.", updatedAt: stamp("2026-10-01")),
                CoachNotes.Decision(id: "bench", date: "2026-10-01", title: "Bench +2.5.", until: "2026-11-01",
                                    updatedAt: stamp("2026-10-01"))
            ],
            journal: [
                CoachNotes.JournalEntry(id: "old", date: "2026-08-01", text: "Summer.", updatedAt: stamp("2026-08-01")),
                CoachNotes.JournalEntry(id: "older-day", date: "2026-10-20", kind: "week", text: "Busy.",
                                        updatedAt: stamp("2026-10-20")),
                CoachNotes.JournalEntry(id: "recent", date: "2026-11-03", kind: "session", text: "Squats easy.",
                                        values: ["pain": 1], updatedAt: stamp("2026-11-03"))
            ]
        )
    }

    // MARK: - Reading

    @Test("coach_notes lists only what counts today and counts the rest under archived")
    func sr_48949c9e_ak_s3fg_currentView() throws {
        let folder = try ExchangeFixture.makeFolder()
        try write(mixedNotebook(), in: folder)
        let result = try ExchangeFixture.tools(folder: folder).call("coach_notes", arguments: [:])
        #expect(result["today"]?.stringValue == "2026-11-05")
        // back lapsed on 29 Oct, hip on 29 Aug, wrist was resolved over 4 weeks ago.
        #expect(Set(ids(result["issues"])) == ["knee", "shoulder", "elbow"])
        #expect(ids(result["agreements"]) == ["sixty"])
        #expect(ids(result["decisions"]) == ["bike"])
        #expect(ids(result["journal"]) == ["recent", "older-day"])
        #expect(result["journalFrom"]?.stringValue == "2026-09-10")
        #expect(result["archived"] == ["issues": 3, "agreements": 1, "decisions": 1, "journal": 1])
    }

    @Test("archive: true lists everything, from: reaches further back in the journal")
    func sr_48949c9e_ak_sdz8_archiveAndFrom() throws {
        let folder = try ExchangeFixture.makeFolder()
        try write(mixedNotebook(), in: folder)
        let tools = ExchangeFixture.tools(folder: folder)
        let all = try tools.call("coach_notes", arguments: ["archive": true])
        #expect(ids(all["issues"]).count == 6)
        #expect(ids(all["agreements"]) == ["sixty", "october"])
        #expect(ids(all["journal"]) == ["recent", "older-day", "old"])
        #expect(all["archived"] == nil)
        #expect(all["decisions"]?.encodedString().contains("\"ended\":true") == true)

        let from = try tools.call("coach_notes", arguments: ["from": "2026-07-01"])
        #expect(ids(from["journal"]) == ["recent", "older-day", "old"])
        #expect(Set(ids(from["issues"])) == ["knee", "shoulder", "elbow"])
    }

    @Test("Each entry carries its age, each complaint its state and recheck day; the hint names what to ask")
    func sr_48949c9e_ak_hjdp_annotations() throws {
        let folder = try ExchangeFixture.makeFolder()
        try write(mixedNotebook(), in: folder)
        let result = try ExchangeFixture.tools(folder: folder).call("coach_notes", arguments: [:])
        guard case .array(let issues)? = result["issues"] else {
            Issue.record("no issues")
            return
        }
        let knee = try #require(issues.first { $0["id"]?.stringValue == "knee" })
        #expect(knee["state"]?.stringValue == "current")
        #expect(knee["recheckDay"]?.stringValue == "2026-11-20")
        #expect(knee["ageDays"]?.intValue == 4)
        let shoulder = try #require(issues.first { $0["id"]?.stringValue == "shoulder" })
        #expect(shoulder["state"]?.stringValue == "unconfirmed")
        let elbow = try #require(issues.first { $0["id"]?.stringValue == "elbow" })
        #expect(elbow["state"]?.stringValue == "resolved")
        #expect(elbow["recheckDay"] == nil)
        guard case .array(let journal)? = result["journal"] else {
            Issue.record("no journal")
            return
        }
        #expect(journal.first?["ageDays"]?.intValue == 2)
        #expect(result["agreements"]?.encodedString().contains("\"ageDays\":35") == true)

        let hint = try #require(result["hint"]?.stringValue)
        #expect(hint.contains("Unconfirmed complaints: shoulder"))
        // back lapsed 7 days ago, hip long ago.
        #expect(hint.contains("no longer counted: back."))
        #expect(!hint.contains("hip"))
    }

    @Test("A notebook close to the size the app reads gets a warning")
    func sr_48949c9e_ak_qt4m_sizeWarning() throws {
        let folder = try ExchangeFixture.makeFolder()
        var notes = mixedNotebook()
        let text = String(repeating: "Long session notes. ", count: 900)
        notes.journal = (0..<200).map {
            CoachNotes.JournalEntry(id: "j\($0)", date: "2026-11-01", text: text, updatedAt: stamp("2026-11-01"))
        }
        try write(notes, in: folder)
        let tools = ExchangeFixture.tools(folder: folder)
        let hint = try tools.call("coach_notes", arguments: [:])["hint"]?.stringValue ?? ""
        #expect(hint.contains("KB of the 4096 KB the app reads"))

        try write(mixedNotebook(), in: folder)
        #expect(try tools.call("coach_notes", arguments: [:])["hint"]?.stringValue?.contains("KB of the") == false)
    }

    @Test("A first journal day that is no real date is refused")
    func sr_48949c9e_ak_ptj0_badFrom() throws {
        let folder = try ExchangeFixture.makeFolder()
        try write(mixedNotebook(), in: folder)
        let tools = ExchangeFixture.tools(folder: folder)
        #expect(throws: ExchangeError.self) { _ = try tools.call("coach_notes", arguments: ["from": "1.10.2026"]) }
        #expect(throws: ExchangeError.self) { _ = try tools.call("coach_notes", arguments: ["from": 3]) }
    }

    // MARK: - Writing

    @Test("A journal entry without id gets one from its day; the same entry again adds nothing")
    func sr_9c3e8027_ak_wnvb_journalEntries() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let entry: JSONValue = [
            "section": "journal",
            "set": ["kind": "session", "text": "Squats easy, knee quiet.\nBench moved well.", "values": ["pain": 1, "rpe": .number(7.5)],
                    "dayId": "DA100001-0000-4000-8000-000000000001"]
        ]
        let first = try update(tools, [entry, ["section": "journal", "set": ["date": "2026-11-04", "text": "Rest day."]]])
        #expect(first["changed"] == .array(["journal › 2026-11-05-1", "journal › 2026-11-04-1"]))
        let again = try update(tools, [entry])
        #expect(again["saved"]?.boolValue == false)

        let second = try update(tools, [["section": "journal", "set": ["kind": "week", "text": "Good week."]]])
        #expect(second["changed"] == .array(["journal › 2026-11-05-2"]))

        let notes = try stored(in: folder)
        #expect(notes.version == 2)
        let saved = try #require(notes.journal.first)
        #expect(saved.date == "2026-11-05")
        #expect(saved.values == ["pain": 1, "rpe": 7.5])
        #expect(saved.text.contains("\n"))
        #expect(saved.dayId == "DA100001-0000-4000-8000-000000000001")
        #expect(notes.journal.count == 3)

        #expect(throws: ExchangeError.self) {
            _ = try update(tools, [["section": "journal", "set": ["date": "2026-11-06", "text": "Tomorrow."]]])
        }
        #expect(throws: ExchangeError.self) {
            _ = try update(tools, [["section": "journal", "set": ["text": "x", "values": ["pain": "low"]]]])
        }
        #expect(throws: ExchangeError.self) { _ = try update(tools, [["section": "journal", "remove": true]]) }
        _ = try update(tools, [["section": "journal", "id": "2026-11-04-1", "remove": true]])
        #expect(try stored(in: folder).journal.count == 2)
    }

    @Test("A changed open complaint needs a recheck day from tomorrow to 8 weeks ahead; resolving clears it")
    func sr_9c3e8027_ak_btfn_recheckDays() throws {
        let folder = try ExchangeFixture.makeFolder()
        var tools = ExchangeFixture.tools(folder: folder)
        func knee(_ set: JSONValue) -> JSONValue { ["section": "issues", "id": "knee", "set": set] }
        let base: JSONValue = ["title": "Knee", "status": "limited", "summary": "RPE 7."]

        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee(["title": "Knee", "summary": "x", "recheckOn": "2026-11-04"])]) }
        // On its recheck day a complaint is unconfirmed again, so today is too early.
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee(["title": "Knee", "summary": "x", "recheckOn": "2026-11-05"])]) }
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee(["title": "Knee", "summary": "x", "recheckOn": "2027-01-01"])]) }
        _ = try update(tools, [knee(base)])
        #expect(try stored(in: folder).issues.first?.recheckOn == nil)
        _ = try update(tools, [knee(["recheckOn": "2026-12-31"])])
        #expect(try stored(in: folder).issues.first?.recheckOn == "2026-12-31")

        // Two months on, the stored recheck day has passed: an edit has to confirm it again.
        let later = ExchangeFixture.now.addingTimeInterval(86_400 * 60)
        tools.now = { later }
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee(["summary": "RPE 8 now."])]) }
        _ = try update(tools, [knee(["summary": "RPE 8 now.", "recheckOn": .null])])
        let renewed = try #require(try stored(in: folder).issues.first)
        #expect(renewed.recheckOn == nil)
        #expect(renewed.recheckDay(calendar: ExchangeFixture.calendar) == "2027-02-01")

        // Another 30 days on it is unconfirmed by default; saying it is the same confirms it.
        let muchLater = later.addingTimeInterval(86_400 * 30)
        tools.now = { muchLater }
        let same = try update(tools, [knee(["status": "limited"])])
        #expect(same["changed"] == .array(["issues › knee (confirmed)"]))
        #expect(try stored(in: folder).issues.first?.updatedAt == muchLater)

        _ = try update(tools, [knee(["recheckOn": "2027-02-20"])])
        _ = try update(tools, [knee(["status": "resolved"])])
        let resolved = try #require(try stored(in: folder).issues.first)
        #expect(resolved.recheckOn == nil)
        #expect(resolved.resolvedOn == "2027-02-03")
    }

    @Test("A save that would make the file larger than the app reads is refused and names the size")
    func sr_9c3e8027_ak_wb8z_fileSize() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let text = String(repeating: "x", count: CoachNotesValidator.Limits.text)
        let changes: [JSONValue] = (0..<220).map {
            ["section": "journal", "id": .string("j\($0)"), "set": ["text": .string(text)]]
        }
        let result = try update(tools, .array(changes))
        #expect(result["saved"]?.boolValue == false)
        #expect(result["reason"]?.stringValue?.contains("4096 KB") == true)
        #expect(!FileManager.default.fileExists(atPath: notesFile(in: folder).path))
    }

    @Test("Changing an entry that had left the default view says it came back from the archive")
    func sr_9c3e8027_ak_sdkk_revived() throws {
        let folder = try ExchangeFixture.makeFolder()
        try write(mixedNotebook(), in: folder)
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try update(tools, [
            ["section": "issues", "id": "back", "set": ["summary": "Still there.", "recheckOn": "2026-11-19"]],
            ["section": "decisions", "id": "bench", "set": ["until": "2026-11-30"]],
            ["section": "issues", "id": "knee", "set": ["summary": "RPE 7, fine."]]
        ])
        #expect(result["changed"] == .array([
            "issues › knee", "issues › back (back from the archive)", "decisions › bench (back from the archive)"
        ]))
    }
}
