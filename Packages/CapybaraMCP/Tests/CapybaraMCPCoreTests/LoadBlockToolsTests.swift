import CapybaraMCPCore
import Foundation
import Testing

/// Issue #1140: `load_block`, a stored block as a draft: one that hasn't begun as a block plan
/// replacing it, the running one as a revision of its open days that saves only what changed.
@Suite("load_block (#1140)")
struct LoadBlockToolsTests {

    static let winterBlockID = "B10C0003-0000-4000-8000-000000000001"

    /// A block that hasn't begun: W1 with a squat Monday (an early start, a note and a lighter
    /// row) and a library ride on Wednesday, W2 (a deload at −10 % for library rides, as an older
    /// export wrote it) with a ride in watts and a library ride.
    static let winterBlock = #"""
    {"id":"B10C0003-0000-4000-8000-000000000001","name":"Winter","startDate":"2026-11-16T00:00:00.000+01:00",
     "createdAt":"2026-11-03T19:00:00.000+01:00","status":"planning","trainingWeekdays":[2,4],
     "plannedOneRepMaxes":{"C0FFEE00-0000-4000-8000-000000000001":180},
     "cycles":[
      {"id":"C1C10003-0000-4000-8000-000000000001","name":"W1","iterations":1,"isRoot":true,\#(ExchangeFixture.progression),
       "days":[
        {"id":"DA100003-0000-4000-8000-000000000001","date":"2026-11-16T00:00:00.000+01:00","iteration":0,
         "type":"strength","status":"planned","checksum":"cccccccccccccccc","note":"Early","startTime":"07:30",
         "exercises":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","status":"planned",
          "plan":[[5,null,100,null,0],[5,8,null,null,0]]}]},
        {"id":"DA100003-0000-4000-8000-000000000002","date":"2026-11-18T00:00:00.000+01:00","iteration":0,
         "type":"cycling","status":"planned","checksum":"dddddddddddddddd",
         "cycling":{"name":"Tempo 2 × 20","segments":[],"templateId":"custom-tempo","scalePercent":-5}}]},
      {"id":"C1C10003-0000-4000-8000-000000000002","name":"W2","iterations":1,"isRoot":false,"deload":true,
       "rideScalePercent":-10,\#(ExchangeFixture.progression),
       "days":[
        {"id":"DA100003-0000-4000-8000-000000000003","date":"2026-11-23T00:00:00.000+01:00","iteration":0,
         "type":"cycling","status":"planned","checksum":"eeeeeeeeeeeeeeee",
         "cycling":{"name":"Easy 45","segments":[{"name":"Easy","seconds":2700,"mode":"free","power":[140,160]}]}},
        {"id":"DA100003-0000-4000-8000-000000000004","date":"2026-11-25T00:00:00.000+01:00","iteration":0,
         "type":"cycling","status":"planned","checksum":"ffffffffffffffff",
         "cycling":{"name":"Tempo 2 × 20","segments":[],"templateId":"custom-tempo"}}]}]}
    """#

    /// The fixture with an FTP, the own ride templates and the winter block; `edit` changes the
    /// context text further.
    static func folder(_ edit: (String) -> String = { $0 }) throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let file = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: #""name":"Alex"}"#, with: #""name":"Alex","power":{"thresholdWatts":280}}"#)
            .replacingOccurrences(of: #""rideTemplates":[]"#, with: RideHistoryToolTests.templates)
            .replacingOccurrences(of: #""blocks":["#, with: #""blocks":["# + winterBlock + ",")
        try Data(edit(text).utf8).write(to: file)
        return folder
    }

    private static func codes(_ result: JSONValue) -> [String] {
        guard case .array(let errors)? = result["errors"] else { return [] }
        return errors.compactMap { $0["code"]?.stringValue }
    }

    /// The message `name` fails with; empty when it doesn't fail.
    private static func failure(_ tools: CapybaraTools, _ name: String, _ arguments: JSONValue) -> String {
        do {
            _ = try tools.call(name, arguments: arguments)
            return ""
        } catch {
            return error.message
        }
    }

    private static func plan(_ tools: CapybaraTools, draft: String, effective: Bool = false) throws -> JSONValue {
        let shown = try tools.call("show_draft", arguments: [
            "draft": .string(draft), "full": true, "effective": .bool(effective)
        ])
        return try #require(shown["plan"])
    }

    private static func days(_ value: JSONValue?) -> [JSONValue] {
        guard case .array(let days)? = value else { return [] }
        return days
    }

    // MARK: - A block that hasn't begun

    @Test("A block that hasn't begun loads as a plan replacing it, with its frozen 1RMs, valid unchanged")
    func sr_3d859bd7_ak_cfc7_loadsUnbegunBlockAsReplacement() throws {
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        let loaded = try tools.call("load_block", arguments: ["block": "Winter"])
        #expect(loaded["kind"]?.stringValue == "block", "\(loaded)")
        #expect(loaded["block"]?["blockId"]?.stringValue == Self.winterBlockID)
        #expect(loaded["block"]?["status"]?.stringValue == "planning")
        guard case .array(let weeks)? = loaded["weeks"] else {
            Issue.record("no weeks in \(loaded)")
            return
        }
        #expect(weeks.count == 2)
        let draft = try #require(loaded["draft"]?.stringValue)
        let plan = try Self.plan(tools, draft: draft)
        #expect(plan["replacesBlockId"]?.stringValue == Self.winterBlockID)
        let start = Self.days(plan["block"]?["startOneRepMaxes"])
        #expect(start.count == 1)
        #expect(start.first?["exerciseId"]?.stringValue == ExchangeFixture.squatID)
        #expect(start.first?["valueKg"]?.doubleValue == 180)
        let monday = Self.days(plan["weeks"]?[0]?["days"]).first
        #expect(monday?["dayId"] == nil)
        #expect(monday?["checksum"] == nil)
        #expect(monday?["date"]?.stringValue == "2026-11-16")
        let sets = monday?["exercises"]?[0]?["sets"]
        #expect(sets?[1]?["rpe"]?.doubleValue == 8)
        #expect(sets?[1]?["plannedKg"] == nil)

        let checked = try tools.call("validate_plan", arguments: ["draft": .string(draft)])
        #expect(checked["valid"]?.boolValue == true, "\(checked)")
        #expect(checked["summary"]?["replaces"]?["blockId"]?.stringValue == Self.winterBlockID)
        #expect(checked["summary"]?["replaces"]?["explicit"]?.boolValue == true)
    }

    @Test("Library rides, rides in watts, start times, notes and lighter rows survive; the week's percentage is folded in")
    func sr_3d859bd7_ak_k1v2_rideDaysRoundTrip() throws {
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        let loaded = try tools.call("load_block", arguments: ["block": "Winter"])
        let draft = try #require(loaded["draft"]?.stringValue)
        let plan = try Self.plan(tools, draft: draft)
        let first = Self.days(plan["weeks"]?[0]?["days"])
        let second = Self.days(plan["weeks"]?[1]?["days"])
        #expect(first.count == 2)
        #expect(second.count == 2)
        #expect(first.first?["startTime"]?.stringValue == "07:30")
        #expect(first.first?["note"]?.stringValue == "Early")
        let lighter = first.first?["exercises"]?[0]?["sets"]?[0]
        #expect(lighter?["weight"]?.doubleValue == 100)
        #expect(lighter?["rpe"] == nil)

        let tempo = first.last?["cycling"]
        #expect(tempo?["templateId"]?.stringValue == "custom-tempo")
        #expect(tempo?["scalePercent"]?.intValue == -5)
        #expect(tempo?["segments"] == nil)
        let easy = second.first?["cycling"]
        #expect(easy?["name"]?.stringValue == "Easy 45")
        #expect(Self.days(easy?["segments"]).count == 1)
        #expect(easy?["scalePercent"] == nil)
        #expect(second.last?["cycling"]?["scalePercent"]?.intValue == -10)
        #expect(plan["weeks"]?[1]?["rideScalePercent"] == nil)
        #expect(plan["weeks"]?[1]?["deload"]?.boolValue == true)
        #expect(loaded.encodedString().contains("W2 scaled its library rides by -10 %"), "\(loaded)")

        let checked = try tools.call("validate_plan", arguments: ["draft": .string(draft)])
        #expect(checked["valid"]?.boolValue == true, "\(checked)")
    }

    // MARK: - The running block

    @Test("The running block loads as a revision of its open days; unchanged it is empty, a changed note saves only that")
    func sr_3d859bd7_ak_yh3g_loadsRunningBlockAsRevision() throws {
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        let loaded = try tools.call("load_block", arguments: [:])
        #expect(loaded["kind"]?.stringValue == "revision", "\(loaded)")
        #expect(loaded["block"]?["name"]?.stringValue == "Autumn strength")
        let rows = ExchangeQueriesTests.objects(loaded["days"])
        #expect(rows.map { $0["dayId"]?.stringValue } == [ExchangeFixture.plannedDayID])
        let draft = try #require(loaded["draft"]?.stringValue)
        let plan = try Self.plan(tools, draft: draft)
        let day = Self.days(plan["days"]).first
        #expect(day?["checksum"]?.stringValue == ExchangeFixture.plannedDayChecksum)
        #expect(day?["sessionType"] == nil)

        let unchanged = try tools.call("validate_plan", arguments: ["draft": .string(draft)])
        #expect(Self.codes(unchanged) == ["revisionEmpty"], "\(unchanged)")

        let patched = try tools.call("patch_plan", arguments: [
            "draft": .string(draft),
            "changes": [["dayId": .string(ExchangeFixture.plannedDayID), "path": "/note", "value": "Knee"]]
        ])
        #expect(patched["valid"]?.boolValue == true, "\(patched)")
        let next = try #require(patched["draft"]?.stringValue)
        let effective = try Self.plan(tools, draft: next, effective: true)
        let saved = Self.days(effective["days"])
        #expect(saved == [[
            "dayId": .string(ExchangeFixture.plannedDayID),
            "checksum": .string(ExchangeFixture.plannedDayChecksum),
            "note": "Knee"
        ]], "\(effective)")
    }

    @Test("A loaded revision deletes a day only by its remove flag, never by taking it out of the array")
    func sr_3d859bd7_ak_pg7n_removeOnlyByFlag() throws {
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        let loaded = try tools.call("load_block", arguments: ["block": "Autumn"])
        let draft = try #require(loaded["draft"]?.stringValue)
        let refused = Self.failure(tools, "patch_plan", [
            "draft": .string(draft), "changes": [["op": "remove", "path": "/days/0"]]
        ])
        #expect(refused.contains("/days/0/remove to true"), "\(refused)")

        let removed = try tools.call("patch_plan", arguments: [
            "draft": .string(draft),
            "changes": [["date": "2026-11-09", "path": "/remove", "value": true]]
        ])
        #expect(removed["valid"]?.boolValue == true, "\(removed)")
        let next = try #require(removed["draft"]?.stringValue)
        let effective = try Self.plan(tools, draft: next, effective: true)
        #expect(Self.days(effective["days"]) == [[
            "dayId": .string(ExchangeFixture.plannedDayID),
            "checksum": .string(ExchangeFixture.plannedDayChecksum),
            "remove": true
        ]], "\(effective)")
    }

    // MARK: - Refused

    @Test("A closed block, repeat weeks not yet created and a day without checksum are refused")
    func sr_3d859bd7_ak_b6sp_refusesClosedOrPending() throws {
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        #expect(Self.failure(tools, "load_block", ["block": "Summer"]).contains("is closed"))

        // The running block's W2 repeats once more than weeks were created from it.
        let week = #""name":"W2","iterations":1,"isRoot":false,"deload":true,"#
        let pending = ExchangeFixture.tools(folder: try Self.folder {
            $0.replacingOccurrences(of: week, with: week.replacingOccurrences(of: "1", with: "2"))
        })
        #expect(Self.failure(pending, "load_block", ["block": "Autumn"]).contains("Create weeks"))

        let noChecksum = ExchangeFixture.tools(folder: try Self.folder {
            $0.replacingOccurrences(of: #","checksum":"0123456789abcdef""#, with: "")
        })
        #expect(Self.failure(noChecksum, "load_block", [:]).contains("open Capybara so it exports again"))
    }
}

private extension JSONValue {
    /// An array's element, nil outside it or for anything else.
    subscript(index: Int) -> JSONValue? {
        guard case .array(let values) = self, values.indices.contains(index) else { return nil }
        return values[index]
    }
}
