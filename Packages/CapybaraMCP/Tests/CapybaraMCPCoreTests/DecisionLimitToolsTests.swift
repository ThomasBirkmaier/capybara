import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Testing round 2 of #1117: a decision with a limit (the own "Tempo 2 × 20" of
/// `RideHistoryToolTests`, ridden at 240 W; the squat of `ExchangeFixture`) is checked against
/// the sessions and the plans, so a plan that drifted past it is named.
@Suite("Decision limits (#1117)")
struct DecisionLimitToolsTests {
    private static let ownID = "0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01"

    /// Writes a notebook whose decisions carry these limits (JSON objects), each in force from
    /// 2026-09-01.
    private static func writeDecisions(_ folder: URL, _ limits: [String: String]) throws {
        let decisions = limits.sorted { $0.key < $1.key }.map { id, limit in
            #"{"id":"\#(id)","date":"2026-09-01","title":"Cap \#(id)","limit":\#(limit),"#
                + #""updatedAt":"2026-09-01T10:00:00.000+02:00"}"#
        }
        let text = #"""
        {"format":"capybara.notes","version":2,"athleteId":"\#(ownID)","updatedAt":"2026-09-01T10:00:00.000+02:00",
         "issues":[],"agreements":[],"decisions":[\#(decisions.joined(separator: ","))],"journal":[]}
        """#
        let coach = folder.appending(path: "Coach", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: coach, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: coach.appending(path: "coach-notes.json"))
    }

    private static func rideTools(cap: Int) throws -> CapybaraTools {
        let folder = try RideHistoryToolTests.makeFolder()
        try writeDecisions(folder, ["tempo-cap": #"{"templateId":"custom-tempo","maxWatts":\#(cap)}"#])
        var tools = ExchangeFixture.tools(folder: folder)
        tools.now = { ExchangeDates.parse("2026-10-10T12:00:00.000+02:00") ?? Date() }
        return tools
    }

    private static func texts(_ value: JSONValue?) -> [String] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap { $0.stringValue ?? $0["text"]?.stringValue }
    }

    @Test("A decision's limit is saved, read back and cleared, and a wrong one is refused with the reason")
    func sr_422f6070_ak_d9qn_limitInTheNotebook() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        func change(_ limit: JSONValue) throws -> JSONValue {
            try tools.call("update_coach_notes", arguments: ["changes": [[
                "section": "decisions", "id": "tempo-cap",
                "set": ["title": "Tempo stays at 230 W", "limit": limit]
            ]]])
        }
        _ = try change(["templateId": "custom-tempo", "maxWatts": 230])
        let read = try tools.call("coach_notes", arguments: [:])
        #expect(read.encodedString().contains(#""limit":{"maxWatts":230,"templateId":"custom-tempo"}"#), "\(read)")

        for wrong: JSONValue in [
            ["templateId": "custom-tempo", "exerciseId": .string(ExchangeFixture.squatID), "maxWatts": 230],
            ["maxWatts": 230],
            ["templateId": "custom-tempo", "maxWatts": 230, "maxKg": 100],
            ["exerciseId": .string(ExchangeFixture.squatID), "maxWatts": 230],
            ["exerciseId": "squat", "maxRPE": 8],
            ["exerciseId": .string(ExchangeFixture.squatID), "maxRPE": 11],
            ["templateId": "custom-tempo", "maxWatts": 230, "watts": 1]
        ] {
            // Refused either way: an argument error, or the validator's problems with nothing saved.
            let answer = try? change(wrong)
            #expect(answer == nil || answer?["saved"]?.boolValue == false, "\(wrong)")
        }
        _ = try change(.null)
        #expect(!(try tools.call("coach_notes", arguments: [:])).encodedString().contains("limit"))

        // A limit this reader can't use leaves the notebook readable; the validator names it.
        let odd = #"{"format":"capybara.notes","version":2,"updatedAt":"2026-09-01T10:00:00.000+02:00","#
            + #""decisions":[{"id":"x","date":"2026-09-01","title":"X","limit":{"exerciseId":"nope","maxRPE":"high"},"#
            + #""updatedAt":"2026-09-01T10:00:00.000+02:00"}]}"#
        let notes = try CoachNotes.decode(Data(odd.utf8))
        #expect(notes.decisions.first?.limit?.exerciseId == nil)
        #expect(CoachNotesValidator.problems(in: notes).contains { $0.path.contains("limit") })
    }

    @Test("Sessions over a limit are named in attention, week_details and session_review")
    func sr_422f6070_ak_jm8y_sessionsOverALimit() throws {
        let tools = try Self.rideTools(cap: 230)
        let attention = Self.texts(try tools.call("export_status", arguments: [:])["attention"]?["items"])
        #expect(attention.contains {
            $0.hasPrefix("Tempo 2 × 20 on 2026-10-08: target 240 W against at most 230 W, over decision tempo-cap")
        }, "\(attention)")
        let week = try tools.call("week_details", arguments: ["block": "B10C0003", "week": "W1"])
        #expect(Self.texts(week["limitBreaches"]).count == 2)
        let review = Self.texts(try tools.call("session_review", arguments: ["day": "2026-10-08"])["findings"])
        #expect(review.contains { $0.contains("over decision tempo-cap") })

        // At the limit nothing is named.
        let held = try Self.rideTools(cap: 240)
        #expect(!Self.texts(try held.call("export_status", arguments: [:])["attention"]?["items"])
            .contains { $0.contains("tempo-cap") })
        #expect(try held.call("week_details", arguments: ["block": "B10C0003", "week": "W1"])["limitBreaches"] == nil)

        // An exercise's logged sets: the squat at RPE 7.5 and 9 against at most 8.
        let folder = try ExchangeFixture.makeFolder()
        try Self.writeDecisions(folder, ["squat-cap": #"{"exerciseId":"\#(ExchangeFixture.squatID)","maxRPE":8}"#])
        var strength = ExchangeFixture.tools(folder: folder)
        strength.now = { ExchangeFixture.now }
        let points = Self.texts(try strength.call("export_status", arguments: [:])["attention"]?["items"])
        #expect(points.contains { $0.contains("Squat 1 of 2 sets over RPE 8, over decision squat-cap") }, "\(points)")
    }

    @Test("validate_plan names a plan's rides and sets over a limit")
    func sr_422f6070_ak_xkfm_plansOverALimit() throws {
        let folder = try RideHistoryToolTests.makeFolder()
        // An FTP, so the planned tempo ride has watts.
        let url = ExchangeFixture.contextFile(in: folder)
        let context = try String(contentsOf: url, encoding: .utf8)
        #expect(context.contains(#""name":"Alex"}"#))
        try Data(context.replacingOccurrences(
            of: #""name":"Alex"}"#, with: #""name":"Alex","power":{"thresholdWatts":280}}"#
        ).utf8).write(to: url)
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "createdBy": "Claude",
            "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
            "block": ["name": "Test Block", "trainingWeekdays": [2]],
            "weeks": [
                ["name": "W1", "days": [
                    ["date": "2026-11-16T00:00:00.000+01:00", "exercises": [
                        ["exerciseId": .string(ExchangeFixture.squatID), "sets": [["reps": 5, "rpe": .number(8)]]]
                    ]],
                    ["date": "2026-11-18T00:00:00.000+01:00", "sessionType": "cycling",
                     "cycling": ["templateId": "custom-tempo", "scalePercent": 0]]
                ]]
            ]
        ]
        let tools = ExchangeFixture.tools(folder: folder)
        #expect(try tools.call("validate_plan", arguments: ["plan": plan])["summary"]?["limitBreaches"] == nil)

        try Self.writeDecisions(folder, [
            "squat-cap": #"{"exerciseId":"\#(ExchangeFixture.squatID)","maxRPE":7.5}"#,
            "tempo-cap": #"{"templateId":"custom-tempo","maxWatts":200}"#
        ])
        let result = try tools.call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        let breaches = Self.texts(result["summary"]?["limitBreaches"])
        #expect(breaches.count == 2, "\(breaches)")
        #expect(breaches.contains { $0.contains("Tempo 2 × 20 at") && $0.contains("decision tempo-cap") })
        #expect(breaches.contains { $0.contains("Squat with 1 sets over RPE 7.5") })
    }
}
