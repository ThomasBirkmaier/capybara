import CapybaraMCPCore
import Foundation
import Testing

@Suite("Plan tools (#524)")
struct PlanToolsTests {

    /// The plans saved into `Plans/` (issue #625); none in the folder itself.
    private func planFiles(in folder: URL) throws -> [String] {
        let loose = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".capyplan") }
        #expect(loose.isEmpty)
        let plans = folder.appending(path: "Plans")
        return ((try? FileManager.default.contentsOfDirectory(atPath: plans.path)) ?? [])
            .filter { $0.hasSuffix(".capyplan") }.sorted()
    }

    /// A ride template as plan JSON text.
    private static func template(
        _ id: String, _ seconds: [Int], basedOn: String? = nil, cadence: Bool = false
    ) -> String {
        let extra = cadence ? #","cadence":{"lower":85,"upper":95}"# : ""
        let segments = seconds.map { seconds in
            #"{"name":"Tempo","seconds":\#(seconds),"mode":"erg","#
                + #""power":{"reference":"threshold","lowerPercent":80,"upperPercent":85}\#(extra)}"#
        }
        let base = basedOn.map { #","basedOn":"\#($0)""# } ?? ""
        return #"{"id":"\#(id)","name":"Tempo","category":"sweetSpot"\#(base),"segments":["#
            + segments.joined(separator: ",") + "]}"
    }

    /// An exchange folder whose athlete has the own template `custom-tempo` (600 s, 900 s).
    private static func folderWithOwnTempo() throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let context = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            .replacingOccurrences(
                of: #""rideTemplates":[]"#, with: #""rideTemplates":["# + template("custom-tempo", [600, 900]) + "]"
            )
        try Data(context.utf8).write(to: url)
        return folder
    }

    @Test("A valid block plan passes the app's validator and writes nothing")
    func sr_b584e197_ak_jv5d_validateBlockPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let result = try ExchangeFixture.tools(folder: folder)
            .call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(result["kind"]?.stringValue == "block")
        #expect(result["valid"]?.boolValue == true)
        #expect(result["errors"] == .array([]))
        #expect(result["summary"]?["days"]?.intValue == 1)
        #expect(try planFiles(in: folder).isEmpty)
    }

    @Test("The summary says per new ride template whether its rides compare with its lineage (issue #856)")
    func sr_b584e197_ak_rkt6_templateVersions() throws {
        let folder = try Self.folderWithOwnTempo()
        let templates = [
            Self.template("custom-tempo", [600, 900], cadence: true),
            Self.template("custom-tempo-long", [600, 1_200], basedOn: "custom-tempo"),
            Self.template("custom-tempo-cadence", [600, 900], basedOn: "custom-tempo", cadence: true),
            Self.template("custom-fresh", [1_800])
        ].joined(separator: ",")
        let planText = ExchangeFixture.validBlockPlan.encodedString()
            .replacingOccurrences(of: #"{"basedOnExportAt""#, with: #"{"rideTemplates":["# + templates + #"],"basedOnExportAt""#)
        let plan = try JSONValue.decode(Data(planText.utf8))

        let result = try ExchangeFixture.tools(folder: folder).call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true)
        guard case .array(let entries)? = result["summary"]?["rideTemplates"] else {
            Issue.record("no rideTemplates in the summary")
            return
        }
        #expect(entries.map { $0["id"]?.stringValue } == ["custom-tempo", "custom-tempo-long", "custom-tempo-cadence", "custom-fresh"])
        #expect(entries.map { $0["comparableWith"]?.stringValue } == ["custom-tempo", nil, "custom-tempo", nil])
        #expect(entries.map { $0["newVersion"]?.boolValue } == [nil, true, nil, nil])

        // Without new templates the summary has none.
        let plain = try ExchangeFixture.tools(folder: folder)
            .call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(plain["summary"]?["rideTemplates"] == nil)
    }

    @Test("A revision's summary says per new ride template whether its rides compare (issue #856)")
    func sr_b584e197_ak_rkt6_revisionTemplateVersions() throws {
        let folder = try Self.folderWithOwnTempo()
        let tools = ExchangeFixture.tools(folder: folder)
        let revisionText = RevisionToolsTests.revision(days: [RevisionToolsTests.lighterMonday]).encodedString()
        let longer = Self.template("custom-tempo-long", [600, 1_200], basedOn: "custom-tempo")
        let withTemplate = revisionText.replacingOccurrences(
            of: #""basedOnExportAt""#, with: #""rideTemplates":["# + longer + #"],"basedOnExportAt""#
        )
        #expect(withTemplate != revisionText)
        let result = try tools.call("validate_plan", arguments: ["plan": JSONValue.decode(fromText: withTemplate)])
        #expect(result["kind"]?.stringValue == "revision")
        #expect(result["valid"]?.boolValue == true, "\(result)")
        guard case .array(let entries)? = result["summary"]?["rideTemplates"] else {
            Issue.record("no rideTemplates in the revision's summary")
            return
        }
        #expect(entries.map { $0["id"]?.stringValue } == ["custom-tempo-long"])
        #expect(entries.first?["newVersion"]?.boolValue == true)
        #expect(entries.first?["comparableWith"] == nil)

        // Without new templates the summary has none.
        let plain = try tools.call(
            "validate_plan", arguments: ["plan": RevisionToolsTests.revision(days: [RevisionToolsTests.lighterMonday])]
        )
        #expect(plain["valid"]?.boolValue == true)
        #expect(plain["summary"]?["rideTemplates"] == nil)
    }

    @Test("An invalid plan lists the app's error with its path")
    func sr_b584e197_ak_jv5d_validateInvalidPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let result = try ExchangeFixture.tools(folder: folder)
            .call("validate_plan", arguments: ["plan": ExchangeFixture.invalidBlockPlan])
        #expect(result["valid"]?.boolValue == false)
        guard case .array(let errors)? = result["errors"] else {
            Issue.record("no errors")
            return
        }
        #expect(errors.contains { $0["code"]?.stringValue == "repsOutOfRange" })
    }

    @Test("A plan given as JSON text validates like an object; garbage is one readable error")
    func sr_b584e197_ak_jv5d_planAsText() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let text = ExchangeFixture.validBlockPlan.encodedString()
        #expect(try tools.call("validate_plan", arguments: ["plan": .string(text)])["valid"]?.boolValue == true)
        let garbage = try tools.call("validate_plan", arguments: ["plan": "not json"])
        #expect(garbage["valid"]?.boolValue == false)
        #expect(throws: ExchangeError.self) { try tools.call("validate_plan", arguments: ["plan": 5]) }
    }

    @Test("Save writes <block name>.capyplan and never overwrites")
    func sr_b584e197_ak_sjjc_savePlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let first = try tools.call("save_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(first["saved"]?.boolValue == true)
        #expect(first["file"]?.stringValue == "Test Block.capyplan")
        let second = try tools.call("save_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(second["file"]?.stringValue == "Test Block 2.capyplan")
        #expect(try planFiles(in: folder) == ["Test Block 2.capyplan", "Test Block.capyplan"])
        let saved = try Data(contentsOf: folder.appending(path: "Plans/Test Block.capyplan"))
        #expect(try JSONValue.decode(saved) == ExchangeFixture.validBlockPlan)
    }

    @Test("Save refuses a plan with errors")
    func sr_b584e197_ak_sjjc_saveInvalidPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let result = try ExchangeFixture.tools(folder: folder)
            .call("save_plan", arguments: ["plan": ExchangeFixture.invalidBlockPlan, "fileName": "x"])
        #expect(result["saved"]?.boolValue == false)
        #expect(try planFiles(in: folder).isEmpty)
    }

    @Test("A file name is cleaned of path parts and the extension")
    func sr_b584e197_ak_sjjc_fileName() throws {
        let folder = try ExchangeFixture.makeFolder()
        let result = try ExchangeFixture.tools(folder: folder)
            .call("save_plan", arguments: ["plan": ExchangeFixture.validBlockPlan, "fileName": "../Winter/Block.capyplan"])
        #expect(result["file"]?.stringValue == "Winter-Block.capyplan")
        #expect(try planFiles(in: folder) == ["Winter-Block.capyplan"])
    }

    @Test("A week plan is checked against the context's blocks and checksums")
    func sr_b584e197_ak_bfkz_weekPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try tools.call("validate_plan", arguments: ["plan": ExchangeFixture.weekPlan])
        #expect(result["kind"]?.stringValue == "week")
        #expect(result["valid"]?.boolValue == true)
        guard case .array(let changes)? = result["summary"]?["changes"] else {
            Issue.record("no changes")
            return
        }
        #expect(changes.first?["from"]?.stringValue == "2026-11-09")
        #expect(changes.first?["to"]?.stringValue == "2026-11-11")
        #expect(changes.first?["newNote"]?.stringValue == "Homeoffice")

        let changed = JSONValue.decode(fromText: ExchangeFixture.weekPlan.encodedString()
            .replacingOccurrences(of: ExchangeFixture.plannedDayChecksum, with: "ffffffffffffffff"))
        let stale = try tools.call("validate_plan", arguments: ["plan": changed])
        #expect(stale["valid"]?.boolValue == false)
        guard case .array(let errors)? = stale["errors"] else {
            Issue.record("no errors")
            return
        }
        #expect(errors.contains { $0["code"]?.stringValue == "weekDayChanged" })
    }

    @Test("Issue #603: factor changes are validated and listed, in block and week plans")
    func sr_b584e197_ak_bfkz_factorChanges() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let adjustment: JSONValue = [
            "exerciseId": .string(ExchangeFixture.pausedSquatID), "oneRepMaxFactor": .number(0.9),
            "reason": "Paused sets above the projection"
        ]
        func adding(_ entries: JSONValue, to plan: JSONValue) -> JSONValue {
            guard case .object(var members) = plan else { return plan }
            members["exerciseAdjustments"] = entries
            return .object(members)
        }
        let block = try tools.call(
            "validate_plan", arguments: ["plan": adding([adjustment], to: ExchangeFixture.validBlockPlan)]
        )
        #expect(block["valid"]?.boolValue == true)
        guard case .array(let changes)? = block["summary"]?["factorChanges"] else {
            Issue.record("no factor changes")
            return
        }
        #expect(changes.first?["exercise"]?.stringValue == "Paused Squat")
        #expect(changes.first?["from"]?.doubleValue == 0.85)
        #expect(changes.first?["to"]?.doubleValue == 0.9)

        let week = try tools.call("validate_plan", arguments: ["plan": adding([adjustment], to: ExchangeFixture.weekPlan)])
        #expect(week["valid"]?.boolValue == true)
        guard case .array(let weekChanges)? = week["summary"]?["factorChanges"] else {
            Issue.record("no factor changes in the week plan")
            return
        }
        #expect(weekChanges.count == 1)

        let squat: JSONValue = [
            "exerciseId": .string(ExchangeFixture.squatID), "oneRepMaxFactor": .number(0.9), "reason": "x"
        ]
        let rejected = try tools.call(
            "validate_plan", arguments: ["plan": adding([squat], to: ExchangeFixture.validBlockPlan)]
        )
        #expect(rejected["valid"]?.boolValue == false)
        guard case .array(let errors)? = rejected["errors"] else {
            Issue.record("no errors")
            return
        }
        #expect(errors.contains { $0["code"]?.stringValue == "adjustmentNotVariation" })
    }

    @Test("Export status lists pending, imported and rejected plans with the error report")
    func sr_b584e197_ak_w4ph_exportStatus() throws {
        let folder = try ExchangeFixture.makeFolder()
        let rejected = folder.appending(path: "Plans/Rejected")
        try FileManager.default.createDirectory(at: rejected, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: rejected.appending(path: "Old.capyplan"))
        try Data("Capybara rejected this plan.\n".utf8).write(to: rejected.appending(path: "Old.capyplan.errors.txt"))
        try Data("{}".utf8).write(to: folder.appending(path: "Plans/Waiting.capyplan"))
        let status = try ExchangeFixture.tools(folder: folder).call("export_status", arguments: [:])
        #expect(status["contextGeneration"]?.intValue == 42)
        #expect(status["historyLagsBehind"]?.boolValue == true)
        #expect(status["pendingPlans"] == ["Waiting.capyplan"])
        guard case .array(let rejectedPlans)? = status["rejectedPlans"] else {
            Issue.record("no rejected plans")
            return
        }
        #expect(rejectedPlans.first?["file"]?.stringValue == "Old.capyplan")
        #expect(rejectedPlans.first?["errors"]?.stringValue?.hasPrefix("Capybara rejected") == true)
    }

    @Test("Issue #625: a folder in the layout before #625 still reads; waiting and rejected plans there count")
    func sr_b584e197_ak_w4ph_legacyLayout() throws {
        let folder = try ExchangeFixture.makeFolder(legacyLayout: true)
        let rejected = folder.appending(path: "rejected")
        try FileManager.default.createDirectory(at: rejected, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: rejected.appending(path: "Old.capyplan"))
        try Data("Capybara rejected this plan.\n".utf8).write(to: rejected.appending(path: "Old.capyplan.errors.txt"))
        try Data("{}".utf8).write(to: folder.appending(path: "Loose.capyplan"))
        let tools = ExchangeFixture.tools(folder: folder)
        let status = try tools.call("export_status", arguments: [:])
        #expect(status["contextGeneration"]?.intValue == 42)
        #expect(status["pendingPlans"] == ["Loose.capyplan"])
        guard case .array(let rejectedPlans)? = status["rejectedPlans"] else {
            Issue.record("no rejected plans")
            return
        }
        #expect(rejectedPlans.first?["errors"]?.stringValue?.hasPrefix("Capybara rejected") == true)
        // New plans go into Plans/ all the same.
        let saved = try tools.call("save_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(saved["folder"]?.stringValue?.hasSuffix("/Plans") == true)
        #expect(saved["file"]?.stringValue == "Test Block.capyplan")
    }

    @Test("A history file (#590) validates with a summary and is saved under its first day")
    func sr_b584e197_ak_bfkz_historyPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try tools.call("validate_plan", arguments: ["plan": ExchangeFixture.historyPlan])
        #expect(result["kind"]?.stringValue == "history")
        #expect(result["valid"]?.boolValue == true)
        #expect(result["summary"]?["sets"]?.intValue == 2)
        guard case .array(let topSets)? = result["summary"]?["topSets"] else {
            Issue.record("no top sets")
            return
        }
        #expect(topSets.first?["kg"] == .number(110))
        guard case .array(let warnings)? = result["warnings"] else {
            Issue.record("no warnings")
            return
        }
        #expect(warnings.contains { $0["code"]?.stringValue == "historySetsWithoutRPE" })
        let saved = try tools.call("save_plan", arguments: ["plan": ExchangeFixture.historyPlan])
        #expect(saved["file"]?.stringValue == "history 2026-10-05.capyplan")
    }

    @Test("Save refuses a plan whose new exercise a waiting plan already declares")
    func sr_b584e197_ak_sjjc_saveRefusesNewExerciseOfWaitingPlan() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        guard case .object(var members) = ExchangeFixture.historyPlan else { return }
        members["newExercises"] = [["key": "zombie", "name": "Zombie Squat", "kind": "accessory"]]
        members["blocks"] = [["name": "Oktober", "weeks": [["name": "W1", "days": [
            ["date": "2026-10-05T12:00:00.000+02:00", "exercises": [
                ["newExerciseKey": "zombie", "sets": [["reps": 10, "weight": .number(40), "rpe": .number(8)]]]
            ]]
        ]]]]]
        let plan = JSONValue.object(members)
        #expect(try tools.call("validate_plan", arguments: ["plan": plan])["valid"]?.boolValue == true)
        let waiting: JSONValue = ["format": "capybara.plan", "newExercises": [["key": "z", "name": " zombie squat "]]]
        let plans = folder.appending(path: "Plans")
        try FileManager.default.createDirectory(at: plans, withIntermediateDirectories: true)
        try Data(waiting.encodedString().utf8).write(to: plans.appending(path: "Earlier.capyplan"))

        let saved = try tools.call("save_plan", arguments: ["plan": plan])
        #expect(saved["saved"]?.boolValue == false)
        #expect(saved["reason"]?.stringValue?.contains("Earlier.capyplan") == true)
        #expect(try planFiles(in: folder) == ["Earlier.capyplan"])

        try FileManager.default.removeItem(at: plans.appending(path: "Earlier.capyplan"))
        #expect(try tools.call("save_plan", arguments: ["plan": plan])["saved"]?.boolValue == true)
    }

    @Test("A history block overlapping a block of the history file is rejected")
    func sr_b584e197_ak_bfkz_historyOverlap() throws {
        let folder = try ExchangeFixture.makeFolder()
        let result = try ExchangeFixture.tools(folder: folder)
            .call("validate_plan", arguments: ["plan": ExchangeFixture.overlappingHistoryPlan])
        #expect(result["valid"]?.boolValue == false)
        guard case .array(let errors)? = result["errors"] else {
            Issue.record("no errors")
            return
        }
        #expect(errors.contains { $0["code"]?.stringValue == "historyOverlapsBlock" })
    }

    @Test("A training log (#589) validates against the context file and is saved under block and week")
    func sr_b584e197_ak_bfkz_trainingLog() throws {
        let folder = try ExchangeFixture.makeFolder()
        let tools = ExchangeFixture.tools(folder: folder)
        let result = try tools.call("validate_plan", arguments: ["plan": ExchangeFixture.trainingLog])
        #expect(result["kind"]?.stringValue == "log")
        #expect(result["valid"]?.boolValue == true)
        #expect(result["summary"]?["sets"]?.intValue == 3)
        #expect(result["summary"]?["uncertainSets"]?.intValue == 1)
        guard case .array(let days)? = result["summary"]?["days"],
              case .array(let exercises)? = days.first?["exercises"] else {
            Issue.record("no days")
            return
        }
        #expect(days.first?["movedFrom"]?.stringValue == "2026-11-09")
        #expect(exercises.last?["extra"]?.boolValue == true)
        let saved = try tools.call("save_plan", arguments: ["plan": ExchangeFixture.trainingLog])
        #expect(saved["file"]?.stringValue == "Autumn strength W2 sheet.capyplan")

        let wrongCode = ExchangeFixture.trainingLog.encodedString().replacingOccurrences(of: "-W2", with: "-W1")
        let rejected = try tools.call("validate_plan", arguments: ["plan": .string(wrongCode)])
        #expect(rejected["valid"]?.boolValue == false)
    }
}

extension JSONValue {
    static func decode(fromText text: String) -> JSONValue {
        (try? JSONValue.decode(Data(text.utf8))) ?? .null
    }
}

// MARK: - Replacing a block (issue #720)

@Suite("Plan tools: replacing a block (#720)")
struct PlanToolsReplacementTests {
    private static let plannedBlockID = "B10C0002-0000-4000-8000-000000000001"

    /// A planned "Test Block" on the plan's day, nothing of it trained, added to the context file.
    private static let plannedBlock = #"""
    {"id":"B10C0002-0000-4000-8000-000000000001","name":"Test Block","startDate":"2026-11-16T00:00:00.000+01:00",
     "createdAt":"2026-11-03T19:00:00.000+01:00","status":"planning","trainingWeekdays":[2],
     "cycles":[{"id":"C1C10002-0000-4000-8000-000000000001","name":"W1","iterations":1,"isRoot":true,
      "progression":{"config":{"repsDelta":0,"rirDelta":0,"setsDelta":0,"weightDeltaAbsolute":0},"type":"none"},
      "accessoryProgression":{"config":{"repsDelta":0,"rirDelta":0,"setsDelta":0,"weightDeltaAbsolute":0},"type":"none"},
      "days":[{"id":"DA100002-0000-4000-8000-000000000001","date":"2026-11-16T00:00:00.000+01:00","iteration":0,
       "type":"strength","status":"planned","checksum":"bbbbbbbbbbbbbbbb",
       "exercises":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","status":"planned",
        "plan":[[5,7,null,null,0]]}]}]}]}
    """#

    private func folderWithPlannedBlock() throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let file = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: #""blocks":["#, with: #""blocks":["# + Self.plannedBlock + ",")
        try Data(text.utf8).write(to: file)
        return folder
    }

    /// Issue #919: the planned block's day after a mere look into its session: the app laid out one
    /// row per planned set, with the plan's reps but no weight, time or check-off.
    private func folderWithOpenedPlannedBlock() throws -> URL {
        let folder = try folderWithPlannedBlock()
        let file = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(
            of: #""plan":[[5,7,null,null,0]]}]}]}]}"#,
            with: #""plan":[[5,7,null,null,0]],"log":[[0,5,null,null,null,null,1]]}]}]}]}"#
        )
        try Data(text.utf8).write(to: file)
        return folder
    }

    @Test("A block whose session was only opened stays replaceable, and its day is not marked logged")
    func sr_70600e98_ak_qmjc_openedDayIsNotLogged() throws {
        let tools = ExchangeFixture.tools(folder: try folderWithOpenedPlannedBlock())
        let replaced = try tools.call("validate_plan", arguments: ["plan": try plan(replacing: Self.plannedBlockID)])
        #expect(replaced["valid"]?.boolValue == true)
        #expect(codes(replaced).isEmpty)

        let week = try tools.call("week_details", arguments: ["block": "B10C0002", "week": "W1"])
        guard case .array(let days)? = week["days"], let day = days.first else {
            Issue.record("no days")
            return
        }
        #expect(day["dayId"]?.stringValue == "DA100002-0000-4000-8000-000000000001")
        #expect(day["logged"] == nil)
    }

    /// The fixture's valid block plan with `replacesBlockId`.
    private func plan(replacing id: String) throws -> JSONValue {
        let text = ExchangeFixture.validBlockPlan.encodedString()
        return try JSONValue.decode(Data(("{\"replacesBlockId\":\"\(id)\"," + text.dropFirst()).utf8))
    }

    private func codes(_ result: JSONValue) -> [String] {
        guard case .array(let errors)? = result["errors"] else { return [] }
        return errors.compactMap { $0["code"]?.stringValue }
    }

    @Test("A matching unstarted block is named as the one the app offers to update")
    func sr_b584e197_ak_r60y_implicitReplacement() throws {
        let tools = ExchangeFixture.tools(folder: try folderWithPlannedBlock())
        let result = try tools.call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(result["valid"]?.boolValue == true)
        #expect(result["summary"]?["replaces"]?["blockId"]?.stringValue == Self.plannedBlockID)
        #expect(result["summary"]?["replaces"]?["explicit"]?.boolValue == false)
    }

    @Test("replacesBlockId replaces an unstarted block and is refused for a started, closed or unknown one")
    func sr_b584e197_ak_r60y_explicitReplacement() throws {
        let tools = ExchangeFixture.tools(folder: try folderWithPlannedBlock())
        let replaced = try tools.call("validate_plan", arguments: ["plan": try plan(replacing: Self.plannedBlockID)])
        #expect(replaced["valid"]?.boolValue == true)
        #expect(replaced["summary"]?["replaces"]?["explicit"]?.boolValue == true)

        let started = try tools.call("validate_plan", arguments: ["plan": try plan(replacing: ExchangeFixture.autumnBlockID)])
        #expect(started["valid"]?.boolValue == false)
        #expect(codes(started) == ["replaceBlockStarted"])

        let closed = try tools.call("validate_plan", arguments: ["plan": try plan(replacing: ExchangeFixture.summerBlockID)])
        #expect(codes(closed) == ["replaceBlockClosed"])

        let unknown = try tools.call("validate_plan", arguments: ["plan": try plan(replacing: UUID().uuidString)])
        #expect(codes(unknown) == ["replaceUnknownBlock"])
    }
}
