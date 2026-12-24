import CapybaraMCPCore
import Foundation
import Testing

@Suite("Revision of the running block (#762)")
struct RevisionToolsTests {

    private static let trainedDayID = "DA100001-0000-4000-8000-000000000001"

    private static func squat(_ sets: Int, rpe: Double) -> JSONValue {
        [
            "exerciseId": .string(ExchangeFixture.squatID),
            "sets": .array(Array(repeating: ["reps": 5, "rpe": .number(rpe)], count: sets))
        ]
    }

    /// Week 2's planned Monday gets a lighter squat, and a second squat day joins on Wednesday.
    static func revision(days: [JSONValue]) -> JSONValue {
        [
            "format": "capybara.plan", "formatVersion": 1, "kind": "revision", "createdBy": "Claude",
            "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
            "blockId": .string(ExchangeFixture.autumnBlockID),
            "note": "Knee: lighter squats",
            "days": .array(days)
        ]
    }

    static let lighterMonday: JSONValue = [
        "dayId": .string(ExchangeFixture.plannedDayID), "checksum": .string(ExchangeFixture.plannedDayChecksum),
        "note": "Knee", "exercises": [squat(3, rpe: 6)]
    ]

    private static let newWednesday: JSONValue = [
        "week": .string(ExchangeFixture.autumnWeek2ID), "date": "2026-11-11T00:00:00.000+01:00",
        "exercises": [squat(2, rpe: 6)]
    ]

    private func codes(_ result: JSONValue) -> [String] {
        guard case .array(let errors)? = result["errors"] else { return [] }
        return errors.compactMap { $0["code"]?.stringValue }
    }

    @Test("A revision is checked against the context file and summarised per day")
    func sr_b584e197_ak_bfkz_validRevision() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let result = try tools.call(
            "validate_plan", arguments: ["plan": Self.revision(days: [Self.lighterMonday, Self.newWednesday])]
        )
        #expect(result["kind"]?.stringValue == "revision")
        #expect(result["valid"]?.boolValue == true, "\(result)")
        let summary = result["summary"]
        #expect(summary?["block"]?.stringValue == "Autumn strength")
        #expect(summary?["untouchedTrainedOrPastDays"]?.intValue == 1)
        guard case .array(let days)? = summary?["days"] else {
            Issue.record("no days")
            return
        }
        #expect(days.count == 2)
        #expect(days.first?["change"]?.stringValue == "change")
        #expect(days.first?["dayId"]?.stringValue == ExchangeFixture.plannedDayID)
        #expect(days.first?["newNote"]?.stringValue == "Knee")
        guard case .array(let exercises)? = days.first?["exercises"] else {
            Issue.record("no exercises")
            return
        }
        #expect(exercises.map(\.stringValue) == ["Squat 3×"])
        #expect(days.last?["change"]?.stringValue == "add")
        #expect(days.last?["to"]?.stringValue == "2026-11-11")
        #expect(days.last?["week"]?.stringValue == "W2")
    }

    @Test("A trained day, a stale checksum and an unknown block are refused")
    func sr_b584e197_ak_bfkz_refusedRevision() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let trained: JSONValue = [
            "dayId": .string(Self.trainedDayID), "checksum": "aaaaaaaaaaaaaaaa", "remove": true
        ]
        let locked = try tools.call("validate_plan", arguments: ["plan": Self.revision(days: [trained])])
        #expect(locked["valid"]?.boolValue == false)
        #expect(codes(locked).contains("weekDayLocked"))

        let stale = JSONValue.decode(fromText: Self.revision(days: [Self.lighterMonday]).encodedString()
            .replacingOccurrences(of: ExchangeFixture.plannedDayChecksum, with: "ffffffffffffffff"))
        #expect(codes(try tools.call("validate_plan", arguments: ["plan": stale])) == ["weekDayChanged"])

        let otherBlock = JSONValue.decode(fromText: Self.revision(days: [Self.lighterMonday]).encodedString()
            .replacingOccurrences(of: ExchangeFixture.autumnBlockID, with: ExchangeFixture.summerBlockID))
        #expect(codes(try tools.call("validate_plan", arguments: ["plan": otherBlock])) == ["weekUnknownBlock"])
    }

    @Test("A revision that removes a week names it and the block's new last day (#855)")
    func sr_b584e197_ak_tftf_removedWeek() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "kind": "revision", "createdBy": "Claude",
            "blockId": .string(ExchangeFixture.autumnBlockID), "note": "Five weeks instead of six",
            "removeWeeks": .array([.string(ExchangeFixture.autumnWeek2ID)]),
            "days": [[
                "dayId": .string(ExchangeFixture.plannedDayID),
                "checksum": .string(ExchangeFixture.plannedDayChecksum), "remove": true
            ]]
        ]
        let result = try tools.call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        let summary = result["summary"]
        guard case .array(let removed)? = summary?["removedWeeks"] else {
            Issue.record("no removedWeeks in \(result)")
            return
        }
        #expect(removed.map(\.stringValue) == ["W2"])
        #expect(summary?["lastDay"]?.stringValue == "2026-11-02")
        guard case .array(let days)? = summary?["days"] else {
            Issue.record("no days")
            return
        }
        #expect(days.map { $0["change"]?.stringValue } == ["remove"])
        #expect(days.first?["dayId"]?.stringValue == ExchangeFixture.plannedDayID)
    }

    @Test("save_plan writes a valid revision under the block's name")
    func sr_b584e197_ak_bfkz_saveRevision() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let saved = try tools.call("save_plan", arguments: ["plan": Self.revision(days: [Self.lighterMonday])])
        #expect(saved["saved"]?.boolValue == true, "\(saved)")
        #expect(saved["file"]?.stringValue == "Autumn strength revision.capyplan")
    }

    @Test("A revision of a block that hasn't begun is checked like one of the running block (#1140)")
    func sr_b584e197_ak_frb2_revisionOfUnbegunBlock() throws {
        let tools = ExchangeFixture.tools(folder: try LoadBlockToolsTests.folder())
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "kind": "revision", "createdBy": "Claude",
            "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
            "blockId": .string(LoadBlockToolsTests.winterBlockID),
            "days": [[
                "dayId": "DA100003-0000-4000-8000-000000000001", "checksum": "cccccccccccccccc",
                "note": "Later", "exercises": [Self.squat(2, rpe: 7)]
            ]]
        ]
        let result = try tools.call("validate_plan", arguments: ["plan": plan])
        #expect(result["kind"]?.stringValue == "revision")
        #expect(result["valid"]?.boolValue == true, "\(result)")
        #expect(result["summary"]?["block"]?.stringValue == "Winter")
        guard case .array(let days)? = result["summary"]?["days"] else {
            Issue.record("no days in \(result)")
            return
        }
        #expect(days.map { $0["change"]?.stringValue } == ["change"])
        #expect(days.first?["newNote"]?.stringValue == "Later")
    }
}
