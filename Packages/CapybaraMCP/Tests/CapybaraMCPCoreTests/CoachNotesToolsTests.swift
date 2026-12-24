import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #662: `coach_notes` and `update_coach_notes`, the only writer of the coach notebook.
@Suite("Coach notebook tools (#662)")
struct CoachNotesToolsTests {

    private static let ownID = "0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01"

    private func notesFile(in folder: URL) -> URL {
        folder.appending(path: "Coach/coach-notes.json")
    }

    private func stored(in folder: URL) throws -> CoachNotes {
        try CoachNotes.decode(Data(contentsOf: notesFile(in: folder)))
    }

    private func update(_ tools: CapybaraTools, _ changes: JSONValue, athlete: String? = nil) throws -> JSONValue {
        var arguments: [String: JSONValue] = ["changes": changes]
        arguments["athlete"] = athlete.map(JSONValue.string)
        return try tools.call("update_coach_notes", arguments: .object(arguments))
    }

    private let knee: JSONValue = [
        "section": "issues", "id": "left-knee",
        "set": ["title": "Left knee", "status": "limited", "summary": "Squats up to RPE 7.", "since": "2026-10-20"]
    ]

    @Test("Without a notebook coach_notes says so instead of failing")
    func sr_9c3e8027_ak_g2zz_readsMissingNotebook() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let result = try tools.call("coach_notes", arguments: [:])
        #expect(result["exists"]?.boolValue == false)
        #expect(result["hint"]?.stringValue?.contains("update_coach_notes") == true)
    }

    @Test("The first change creates the file with the athlete's id, and coach_notes reads it back")
    func sr_9c3e8027_ak_g2zz_createsNotebook() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try update(tools, [
            knee,
            ["section": "week", "set": ["days": ["tue": "office", "wed": "home"], "note": "Office days stay short."]],
            ["section": "agreements", "id": "sixty", "set": ["text": "Strength sessions take 60 minutes at most."]],
            ["section": "decisions", "id": "bike-focus", "set": ["title": "Next block builds the bike."]],
            ["section": "preferences", "set": ["likes": ["Pause bench"], "avoids": ["Dips"]]]
        ])
        #expect(result["saved"]?.boolValue == true)
        #expect(result["changed"] == .array([
            "issues › left-knee", "agreements › sixty", "decisions › bike-focus", "week", "preferences"
        ]))

        let notes = try stored(in: folder)
        #expect(notes.athleteId?.uuidString == Self.ownID)
        #expect(notes.updatedAt == ExchangeFixture.now)
        #expect(notes.issues.first?.status == .limited)
        #expect(notes.issues.first?.updatedAt == ExchangeFixture.now)
        #expect(notes.week?.days == ["tue": .office, "wed": .home])
        #expect(notes.agreements.first?.since == "2026-11-05")
        #expect(notes.decisions.first?.date == "2026-11-05")
        #expect(notes.preferences?.avoids == ["Dips"])
        #expect(CoachNotesValidator.problems(in: notes, calendar: ExchangeFixture.calendar).isEmpty)

        let read = try tools.call("coach_notes", arguments: [:])
        #expect(read["format"]?.stringValue == "capybara.notes")
        #expect(read["issues"]?.encodedString().contains("left-knee") == true)
    }

    @Test("A change touches only the fields it names and stamps only the entry it changed")
    func sr_9c3e8027_ak_rx44_mergesFields() throws {
        let folder = try ExchangeFixture.makeFolder()
        var tools = ExchangeFixture.tools(folder: folder)
        _ = try update(tools, [
            knee, ["section": "agreements", "id": "sixty", "set": ["text": "Sixty minutes at most."]]
        ])
        let later = ExchangeFixture.now.addingTimeInterval(86_400 * 7)
        tools.now = { later }
        let result = try update(tools, [
            ["section": "issues", "id": "left-knee", "set": ["status": "resolved", "since": .null]],
            ["section": "agreements", "id": "sixty", "set": ["text": "Sixty minutes at most."]]
        ])
        #expect(result["changed"] == .array(["issues › left-knee"]))

        let notes = try stored(in: folder)
        let issue = try #require(notes.issues.first)
        #expect(issue.title == "Left knee")
        #expect(issue.status == .resolved)
        #expect(issue.resolvedOn == "2026-11-12")
        #expect(issue.since == nil)
        #expect(issue.updatedAt == later)
        #expect(notes.agreements.first?.updatedAt == ExchangeFixture.now)

        // Open again: the day it was resolved goes.
        _ = try update(tools, [["section": "issues", "id": "left-knee", "set": ["status": "watch"]]])
        #expect(try stored(in: folder).issues.first?.resolvedOn == nil)
    }

    @Test("Sending what the notebook already says saves nothing")
    func sr_9c3e8027_ak_rx44_unchanged() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        _ = try update(tools, [knee])
        let before = try Data(contentsOf: notesFile(in: folder))
        let result = try update(tools, [knee])
        #expect(result["saved"]?.boolValue == false)
        #expect(try Data(contentsOf: notesFile(in: folder)) == before)
    }

    @Test("Removing takes an entry or a whole section out; an unknown id is an error")
    func sr_9c3e8027_ak_qqfx_removes() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        _ = try update(tools, [knee, ["section": "week", "set": ["days": ["mon": "home", "tue": "office"]]]])
        _ = try update(tools, [["section": "week", "set": ["days": ["mon": .null]]]])
        #expect(try stored(in: folder).week?.days == ["tue": .office])
        let result = try update(tools, [
            ["section": "issues", "id": "left-knee", "remove": true], ["section": "week", "remove": true]
        ])
        #expect(result["changed"] == .array(["issues › left-knee (removed)", "week (removed)"]))
        let notes = try stored(in: folder)
        #expect(notes.issues.isEmpty)
        #expect(notes.week == nil)
        #expect(throws: ExchangeError.self) {
            _ = try update(tools, [["section": "issues", "id": "left-knee", "remove": true]])
        }
    }

    @Test("A notebook over its limits is not saved, and every problem is named")
    func sr_9c3e8027_ak_d43w_refusesBrokenLimits() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let long = String(repeating: "a", count: CoachNotesValidator.Limits.text + 1)
        let result = try update(tools, [
            ["section": "issues", "id": "left-knee", "set": ["summary": "No title given."]],
            ["section": "agreements", "id": "long", "set": ["text": .string(long)]],
            ["section": "decisions", "id": "d1", "set": ["title": "Deadlift once a week.", "date": "25.11.2026"]]
        ])
        #expect(result["saved"]?.boolValue == false)
        guard case .array(let problems)? = result["problems"] else {
            Issue.record("no problems")
            return
        }
        let texts = problems.compactMap(\.stringValue)
        #expect(texts.count == 3)
        #expect(texts.contains { $0.hasPrefix("issues › left-knee › title") })
        #expect(texts.contains { $0.hasPrefix("agreements › long › text") })
        #expect(texts.contains { $0.hasPrefix("decisions › d1 › date") })
        #expect(!FileManager.default.fileExists(atPath: notesFile(in: folder).path))
    }

    @Test("Changes that don't fit the format are refused with what is allowed")
    func sr_9c3e8027_ak_d43w_refusesMalformedChanges() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let bad: [JSONValue] = [
            [],
            [["section": "notes", "set": ["text": "x"]]],
            [["section": "issues", "set": ["title": "Knee"]]],
            [["section": "issues", "id": "Left Knee", "set": ["title": "Knee"]]],
            [["section": "issues", "id": "knee"]],
            [["section": "issues", "id": "knee", "set": ["severity": "high"]]],
            [["section": "issues", "id": "knee", "set": ["title": "Knee", "status": "flaring"]]],
            [["section": "issues", "id": "knee", "set": ["title": .null]]],
            [["section": "week", "set": ["days": ["xyz": "home"]]]],
            [["section": "week", "set": ["days": ["mon": "night-shift"]]]],
            [["section": "preferences", "set": ["likes": "Pause bench"]]]
        ]
        for changes in bad {
            #expect(throws: ExchangeError.self, "\(changes.encodedString())") {
                _ = try update(tools, changes)
            }
        }
    }

    @Test("A coached athlete has their own notebook in their folder")
    func sr_9c3e8027_ak_g2zz_coachedAthlete() throws {
        let folder = try ExchangeFixture.makeFolder()
        let anna = folder.appending(path: "Athletes/Anna/Export")
        try FileManager.default.createDirectory(at: anna, withIntermediateDirectories: true)
        let context = ExchangeFixture.context.replacingOccurrences(
            of: #""id":"\#(Self.ownID)","name":"Alex""#,
            with: #""coached":true,"id":"\#(AthleteToolsTests.annaID)","name":"Anna""#
        )
        try Data(context.utf8).write(to: anna.appending(path: "capybara-context.json"))
        let tools = ExchangeFixture.tools(folder: folder)

        _ = try update(tools, [knee], athlete: "Anna")
        let annaFolder = folder.appending(path: "Athletes/Anna")
        #expect(try stored(in: annaFolder).athleteId?.uuidString == AthleteToolsTests.annaID)
        #expect(!FileManager.default.fileExists(atPath: notesFile(in: folder).path))
        #expect(try tools.call("coach_notes", arguments: [:])["exists"]?.boolValue == false)
        #expect(try tools.call("coach_notes", arguments: ["athlete": "Anna"])["issues"] != nil)
    }

    @Test("A notebook of another athlete, a newer or a broken file is never overwritten")
    func sr_9c3e8027_ak_d43w_leavesForeignFilesAlone() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let file = notesFile(in: folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)

        let newer = Data(#"{"format":"capybara.notes","version":3,"updatedAt":"2026-11-01T10:00:00+01:00"}"#.utf8)
        try newer.write(to: file)
        #expect(throws: ExchangeError.self) { _ = try tools.call("coach_notes", arguments: [:]) }
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee]) }
        #expect(try Data(contentsOf: file) == newer)

        try Data("{".utf8).write(to: file)
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee]) }

        // Somebody else's notebook left in the folder counts as none, as in the app, and stays.
        let foreign = Data(#"""
            {"format":"capybara.notes","version":1,"athleteId":"\#(AthleteToolsTests.annaID)",
             "updatedAt":"2026-11-01T10:00:00+01:00",
             "agreements":[{"id":"hers","text":"Hers.","updatedAt":"2026-11-01T10:00:00+01:00"}]}
            """#.utf8)
        try foreign.write(to: file)
        #expect(try tools.call("coach_notes", arguments: [:])["exists"]?.boolValue == false)
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee]) }
        #expect(try Data(contentsOf: file) == foreign)

        // An entry the reader has to leave out would be lost by a save, so nothing is saved.
        let halfBroken = Data(#"""
            {"format":"capybara.notes","version":1,"updatedAt":"2026-11-01T10:00:00+01:00",
             "decisions":[{"id":"d1","date":"2026-11-01","title":"Kept.","updatedAt":"2026-11-01T10:00:00+01:00"},
                          {"id":"d2","date":"2026-11-01","title":"No stamp."}]}
            """#.utf8)
        try halfBroken.write(to: file)
        #expect(try tools.call("coach_notes", arguments: [:])["unreadableEntries"]?.intValue == 1)
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee]) }
        #expect(try Data(contentsOf: file) == halfBroken)

        // Issue #1073: the same for a journal entry the reader leaves out.
        let brokenJournal = Data(#"""
            {"format":"capybara.notes","version":2,"updatedAt":"2026-11-01T10:00:00+01:00",
             "journal":[{"id":"j1","date":"2026-11-01","text":"Kept.","updatedAt":"2026-11-01T10:00:00+01:00"},
                        {"id":"j2","text":"No day.","updatedAt":"2026-11-01T10:00:00+01:00"}]}
            """#.utf8)
        try brokenJournal.write(to: file)
        #expect(try tools.call("coach_notes", arguments: [:])["unreadableEntries"]?.intValue == 1)
        #expect(throws: ExchangeError.self) { _ = try update(tools, [knee]) }
        #expect(try Data(contentsOf: file) == brokenJournal)
    }

    @Test("Texts are stored trimmed, and a week or preferences that say nothing are not stored")
    func sr_9c3e8027_ak_rx44_tidiesValues() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try update(tools, [
            ["section": "issues", "id": "left-knee",
             "set": ["title": " Left knee\n", "summary": "Squats up to RPE 7. ", "helps": "  "]],
            ["section": "week", "set": ["days": ["sat": .null]]],
            ["section": "preferences", "set": ["likes": [" "]]]
        ])
        #expect(result["changed"] == .array(["issues › left-knee"]))
        let notes = try stored(in: folder)
        #expect(notes.issues.first?.title == "Left knee")
        #expect(notes.issues.first?.summary == "Squats up to RPE 7.")
        #expect(notes.issues.first?.helps == nil)
        #expect(notes.week == nil)
        #expect(notes.preferences == nil)

        // Taking the last day out takes the week out.
        _ = try update(tools, [["section": "week", "set": ["days": ["tue": "office"]]]])
        let emptied = try update(tools, [["section": "week", "set": ["days": ["tue": .null]]]])
        #expect(emptied["changed"] == .array(["week (removed)"]))
        #expect(try stored(in: folder).week == nil)
    }

    @Test("Changes that cancel out within one call mark nothing")
    func sr_9c3e8027_ak_rx44_cancellingChanges() throws {
        let folder = try ExchangeFixture.makeFolder()
        var tools = ExchangeFixture.tools(folder: folder)
        _ = try update(tools, [knee])
        tools.now = { ExchangeFixture.now.addingTimeInterval(3_600) }
        let result = try update(tools, [
            ["section": "issues", "id": "left-knee", "set": ["status": "watch"]],
            ["section": "issues", "id": "left-knee", "set": ["status": "limited"]]
        ])
        #expect(result["saved"]?.boolValue == false)
        #expect(try stored(in: folder).issues.first?.updatedAt == ExchangeFixture.now)
    }

    @Test("inPlan marks a decision as in the plan or not yet; null clears it, other values are refused (#1062)")
    func sr_9c3e8027_ak_kmn2_inPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        _ = try update(tools, [
            ["section": "decisions", "id": "two-rides", "set": ["title": "Two rides a week."]],
            ["section": "decisions", "id": "vo2-260", "set": ["title": "30/15 stays at 260 W.", "inPlan": false]]
        ])
        #expect(try stored(in: folder).decisions.map(\.inPlan) == [nil, false])

        // coach_notes lists what isn't in the plan yet first.
        let read = try tools.call("coach_notes", arguments: [:])
        let firstID = read["decisions"].flatMap { value -> String? in
            guard case .array(let entries) = value else { return nil }
            return entries.first?["id"]?.stringValue
        }
        #expect(firstID == "vo2-260")

        _ = try update(tools, [["section": "decisions", "id": "vo2-260", "set": ["inPlan": true]]])
        #expect(try stored(in: folder).decisions.last?.inPlan == true)
        #expect(try stored(in: folder).decisions.last?.title == "30/15 stays at 260 W.")
        _ = try update(tools, [["section": "decisions", "id": "vo2-260", "set": ["inPlan": .null]]])
        #expect(try stored(in: folder).decisions.last?.inPlan == nil)

        #expect(throws: ExchangeError.self) {
            _ = try update(tools, [["section": "decisions", "id": "vo2-260", "set": ["inPlan": "yes"]]])
        }
        #expect(throws: ExchangeError.self) {
            _ = try update(tools, [["section": "agreements", "id": "sixty", "set": ["text": "Sixty.", "inPlan": true]]])
        }
    }
}
