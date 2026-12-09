import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #649: the tools that replace reading the context file, the plan drafts and the caps.
@Suite("Token-lean planning tools (#649)")
struct PlanningToolsTests {

    private func tools(_ folder: URL? = nil) throws -> CapybaraTools {
        ExchangeFixture.tools(folder: try folder ?? ExchangeFixture.makeFolder())
    }

    // MARK: - profile

    @Test("profile: 1RMs, open blocks with training weekdays, session timing")
    func sr_65393363_ak_jc9h_profile() throws {
        let result = try tools().call("profile", arguments: [:])
        #expect(result["athlete"]?["athleteId"]?.stringValue == "0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01")
        let maxes = ExchangeQueriesTests.objects(result["oneRepMaxes"])
        #expect(maxes.first?["exercise"]?.stringValue == "Squat")
        #expect(maxes.first?["kg"]?.doubleValue == 182.5)
        #expect(result["categories"] == ["Back", "Main Lifts"])
        guard case .array(let blocks)? = result["blocks"] else {
            Issue.record("no blocks")
            return
        }
        // The last closed block (summer) and the running one.
        #expect(blocks.compactMap { $0["name"]?.stringValue } == ["Summer strength", "Autumn strength"])
        #expect(blocks.last?["trainingWeekdays"] == [2])
        #expect(blocks.last?["weekdayNames"]?.stringValue == "Mon")
        #expect(result["sessionTiming"]?["days"]?.intValue == 1)
        #expect(result["sessionTiming"]?["durationMinutes"]?.intValue == 62)
        #expect(result["sessionTiming"]?["setsPerSession"]?.intValue == 3)
    }

    // MARK: - week_details

    @Test("week_details: today's week by default, ids, checksums and sheet day of every day")
    func sr_65393363_ak_jc9h_weekDetails() throws {
        let tools = try tools()
        let current = try tools.call("week_details", arguments: [:])
        #expect(current["week"]?.stringValue == "W1")
        #expect(current["blockId"]?.stringValue == ExchangeFixture.autumnBlockID)

        let next = try tools.call("week_details", arguments: ["week": "2"])
        #expect(next["weekId"]?.stringValue == ExchangeFixture.autumnWeek2ID)
        #expect(next["deload"]?.boolValue == true)
        // Issue #919: the code ends in the check over the week and its strength days.
        let ids = ["0B7E1C5A-2D4F-4E8A-9C3B-6A1D2E3F4A01", ExchangeFixture.autumnBlockID,
                   ExchangeFixture.autumnWeek2ID, ExchangeFixture.plannedDayID].compactMap(UUID.init(uuidString:))
        try #require(ids.count == 4)
        let expectedCode = InterchangeSheetCode(
            profileID: ids[0], blockID: ids[1], weekNumber: 2, weekID: ids[2], strengthDayIDs: [ids[3]]
        )
        #expect(next["sheetCode"]?.stringValue == expectedCode.text)
        #expect(expectedCode.text.hasPrefix("0B7E-B10C00-W2-"))
        guard case .array(let days)? = next["days"], let day = days.first else {
            Issue.record("no days")
            return
        }
        #expect(day["dayId"]?.stringValue == ExchangeFixture.plannedDayID)
        #expect(day["checksum"]?.stringValue == ExchangeFixture.plannedDayChecksum)
        #expect(day["sheetDay"]?.intValue == 1)
        #expect(day["weekday"]?.stringValue == "Mon")
        guard case .array(let exercises)? = day["exercises"] else {
            Issue.record("no exercises")
            return
        }
        #expect(exercises.first?["planned"]?.stringValue == "2× 5@7")

        // A block id's start (as a sheet code prints it, longer here to tell the fixture's apart).
        let bySheet = try tools.call("week_details", arguments: ["block": "B10C0001", "week": "W2"])
        #expect(bySheet["weekId"]?.stringValue == ExchangeFixture.autumnWeek2ID)
        #expect(throws: ExchangeError.self) { try tools.call("week_details", arguments: ["week": "9"]) }
    }

    @Test("The planned-set summary groups equal neighbours")
    func sr_65393363_ak_jc9h_setSummary() {
        let columns = ["reps", "rpe", "weightKg", "durationSeconds", "amrap"]
        func row(_ cells: [ExchangeData.Cell]) -> ExchangeData.Row { ExchangeData.Row(cells: cells, columns: columns) }
        let sets = [
            row([.int(3), .int(8), .null, .null, .int(0)]),
            row([.int(5), .double(7.5), .null, .null, .int(0)]),
            row([.int(5), .double(7.5), .null, .null, .int(0)]),
            row([.int(5), .int(8), .null, .null, .int(1)]),
            row([.null, .int(7), .double(12.5), .int(45), .int(0)])
        ]
        #expect(ExchangeQueries.setSummary(sets) == "3@8, 2× 5@7.5, 5@8+, 45s 12.5kg@7")
    }

    // MARK: - ride_templates

    @Test("ride_templates: a table, one template in full by id")
    func sr_65393363_ak_jc9h_rideTemplates() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let template = #"""
            "rideTemplates":[{"id":"threshold-2x10","name":"Schwelle 2×10","category":"threshold","basedOn":"threshold-3x8","segments":[
             {"name":"Warm-up","seconds":600,"mode":"erg","power":{"reference":"threshold","lowerPercent":50,"upperPercent":60}},
             {"name":"Work","seconds":1200,"mode":"erg","power":{"reference":"threshold","lowerPercent":95,"upperPercent":100}}]}]
            """#
        try Data(text.replacingOccurrences(of: #""rideTemplates":[]"#, with: template).utf8).write(to: url)
        let tools = try tools(folder)
        let list = try tools.call("ride_templates", arguments: [:])
        let rows = ExchangeQueriesTests.objects(list["templates"])
        #expect(rows.first?["id"]?.stringValue == "threshold-2x10")
        #expect(rows.first?["minutes"]?.intValue == 30)
        #expect(rows.first?["basedOn"]?.stringValue == "threshold-3x8")
        #expect(try tools.call("ride_templates", arguments: ["category": "sprint"])["count"]?.intValue == 0)
        let one = try tools.call("ride_templates", arguments: ["id": "threshold-2x10"])
        guard case .array(let segments)? = one["segments"] else {
            Issue.record("no segments")
            return
        }
        #expect(segments.count == 2)
        #expect(throws: ExchangeError.self) { try tools.call("ride_templates", arguments: ["id": "nope"]) }
    }

    // MARK: - Drafts

    @Test("validate_plan returns a draft; patch_plan fixes it; save_plan saves it by id")
    func sr_3570f66d_ak_b1x5_draftFlow() throws {
        let folder = try ExchangeFixture.makeFolder()
        let drafts = PlanDrafts()
        var tools = CapybaraTools(folder: ExchangeFolder(url: folder), calendar: ExchangeFixture.calendar, drafts: drafts)
        tools.now = { ExchangeFixture.now }

        let invalid = try tools.call("validate_plan", arguments: ["plan": ExchangeFixture.invalidBlockPlan])
        #expect(invalid["valid"]?.boolValue == false)
        let draft = try #require(invalid["draft"]?.stringValue)
        #expect(draft.hasPrefix("draft-"))

        let fixed = try tools.call("patch_plan", arguments: [
            "draft": .string(draft),
            "changes": [["path": "/weeks/0/days/0/exercises/0/sets/0/reps", "value": 5]]
        ])
        #expect(fixed["valid"]?.boolValue == true)
        let fixedDraft = try #require(fixed["draft"]?.stringValue)
        #expect(fixedDraft != draft)

        // An unsaved draft can't be saved while it has errors; the fixed one can, by its id.
        #expect(try tools.call("save_plan", arguments: ["draft": .string(draft)])["saved"]?.boolValue == false)
        let saved = try tools.call("save_plan", arguments: ["draft": .string(fixedDraft)])
        #expect(saved["saved"]?.boolValue == true)
        #expect(saved["file"]?.stringValue == "Test Block.capyplan")
        #expect(saved["validation"] == nil)

        #expect(throws: ExchangeError.self) { try tools.call("save_plan", arguments: ["draft": "draft-0000000000"]) }
        #expect(throws: ExchangeError.self) { try tools.call("patch_plan", arguments: ["draft": .string(draft)]) }
    }

    @Test("A draft lives only in the server's memory and is found by its id")
    func sr_3570f66d_ak_b1x5_draftsInMemory() throws {
        let drafts = PlanDrafts()
        let id = drafts.store(Data("{}".utf8))
        #expect(id == drafts.store(Data("{}".utf8)))
        #expect(try drafts.plan(" \(id) ") == Data("{}".utf8))
        #expect(throws: ExchangeError.self) { try PlanDrafts().plan(id) }
    }

    @Test("JSON Pointer changes: set, append, insert, remove, and readable errors")
    func sr_3570f66d_ak_dtwz_patching() throws {
        let value: JSONValue = ["weeks": [["name": "W1", "days": [1, 2]]]]
        #expect(try value.patched("/weeks/0/name", operation: .set, value: "A")["weeks"]
            == [["name": "A", "days": [1, 2]]])
        #expect(try value.patched("/weeks/0/days/-", operation: .set, value: 3)["weeks"]
            == [["name": "W1", "days": [1, 2, 3]]])
        #expect(try value.patched("/weeks/0/days/0", operation: .insert, value: 0)["weeks"]
            == [["name": "W1", "days": [0, 1, 2]]])
        #expect(try value.patched("/weeks/0/days/1", operation: .remove, value: nil)["weeks"]
            == [["name": "W1", "days": [1]]])
        #expect(try value.patched("/weeks/0/deload", operation: .set, value: true)["weeks"]
            == [["name": "W1", "days": [1, 2], "deload": true]])
        #expect(throws: ExchangeError.self) { try value.patched("/weeks/5/name", operation: .set, value: "x") }
        #expect(throws: ExchangeError.self) { try value.patched("weeks", operation: .set, value: "x") }
        #expect(throws: ExchangeError.self) { try value.patched("/weeks/0/name/x", operation: .set, value: "x") }
        #expect(throws: ExchangeError.self) { try value.patched("/weeks/0/name", operation: .set, value: nil) }
        #expect(throws: ExchangeError.self) { try value.patched("/weeks/00/name", operation: .set, value: "x") }
        #expect(throws: ExchangeError.self) { try value.patched("/weeks/+0/name", operation: .set, value: "x") }
    }

    // MARK: - Caps

    @Test("export_status lists the newest five imported plans and one error report")
    func sr_b584e197_ak_w4ph_exportStatusCaps() throws {
        let folder = try ExchangeFixture.makeFolder()
        let imported = folder.appending(path: "Plans/Imported")
        let rejected = folder.appending(path: "Plans/Rejected")
        for directory in [imported, rejected] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for index in 1...7 {
            try Data("{}".utf8).write(to: imported.appending(path: "Plan \(index).capyplan"))
        }
        for name in ["A", "B"] {
            try Data("{}".utf8).write(to: rejected.appending(path: "\(name).capyplan"))
            let report = String(repeating: "x", count: 3_000)
            try Data(report.utf8).write(to: rejected.appending(path: "\(name).capyplan.errors.txt"))
        }
        let status = try tools(folder).call("export_status", arguments: [:])
        guard case .array(let importedPlans)? = status["importedPlans"],
              case .array(let rejectedPlans)? = status["rejectedPlans"] else {
            Issue.record("no plan lists")
            return
        }
        #expect(importedPlans.count == 5)
        #expect(status["importedPlanCount"]?.intValue == 7)
        #expect(rejectedPlans.count == 2)
        #expect(rejectedPlans.filter { $0["errors"] != nil }.count == 1)
        #expect((rejectedPlans.first?["errors"]?.stringValue?.count ?? 0) < 2_100)
    }

    @Test("weekly_series without a range: the last 16 weeks, with the older ones counted")
    func sr_65393363_ak_b3j4_weeklySeriesDefault() throws {
        let result = try tools().call("weekly_series", arguments: [:])
        #expect(result["from"]?.stringValue == "2026-07-16")
        #expect(result["lifts"]?["Squat"] != nil)
        let recent = try tools().call("weekly_series", arguments: ["from": "2026-10-01"])
        #expect(recent["earlierWeekRows"]?.intValue == 1)
    }
}
