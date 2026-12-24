import CapybaraMCPCore
import Foundation
import Testing

/// Issue #1140: drafts patched by day instead of by index, every failing change named at once,
/// the summary cut to what a patch touched, and `show_draft`.
@Suite("Drafts by day (#1140)")
struct DraftToolsTests {

    private static func squat(_ rpes: [Double]) -> JSONValue {
        [
            "exerciseId": .string(ExchangeFixture.squatID),
            "sets": .array(rpes.map { ["reps": 5, "rpe": .number($0)] })
        ]
    }

    /// A block from Monday 2026-11-16: W1 with a squat Monday and a Thursday holding a squat day
    /// and an easy ride, W2 with a squat Monday.
    static let plan: JSONValue = [
        "format": "capybara.plan", "formatVersion": 1, "createdBy": "Claude",
        "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
        "block": ["name": "Winter", "trainingWeekdays": [2, 5]],
        "weeks": [
            ["name": "W1", "days": [
                ["date": "2026-11-16T00:00:00.000+01:00", "exercises": [squat([8, 7.5])]],
                ["date": "2026-11-19T00:00:00.000+01:00", "exercises": [squat([7])]],
                ["date": "2026-11-19T00:00:00.000+01:00", "sessionType": "cycling", "cycling": [
                    "name": "Easy 30",
                    "segments": [["name": "Easy", "seconds": 1800, "mode": "free", "power": [140, 160]]]
                ]]
            ]],
            ["name": "W2", "days": [
                ["date": "2026-11-23T00:00:00.000+01:00", "exercises": [squat([8, 8])]]
            ]]
        ]
    ]

    private static func tools() throws -> CapybaraTools {
        ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
    }

    /// The draft id of `plan` checked by `tools`.
    private static func draft(_ tools: CapybaraTools, _ plan: JSONValue = plan) throws -> String {
        let result = try tools.call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        return try #require(result["draft"]?.stringValue)
    }

    /// The message `patch_plan` fails with; empty when it doesn't fail.
    private static func failure(_ tools: CapybaraTools, draft: String, _ changes: JSONValue) -> String {
        do {
            _ = try tools.call("patch_plan", arguments: ["draft": .string(draft), "changes": changes])
            return ""
        } catch {
            return error.message
        }
    }

    private static func show(_ tools: CapybaraTools, _ arguments: [String: JSONValue]) throws -> JSONValue {
        try tools.call("show_draft", arguments: .object(arguments))
    }

    // MARK: - By day

    @Test("A change names its day by date and kind, or a revision's day by its id; a wrong or unclear date names the days")
    func sr_3570f66d_ak_x5bn_patchByDate() throws {
        let tools = try Self.tools()
        let draft = try Self.draft(tools)
        let patched = try tools.call("patch_plan", arguments: [
            "draft": .string(draft),
            "changes": [
                ["date": "2026-11-19", "sessionType": "strength", "path": "/exercises/0/sets/0/rpe", "value": 6],
                ["date": "2026-11-19", "sessionType": "ride", "path": "/cycling/name", "value": "Easy ride"]
            ]
        ])
        #expect(patched["valid"]?.boolValue == true, "\(patched)")
        let next = try #require(patched["draft"]?.stringValue)
        let strength = try Self.show(tools, ["draft": .string(next), "date": "2026-11-19", "sessionType": "strength"])
        #expect(strength["path"]?.stringValue == "/weeks/0/days/1")
        #expect(strength["day"]?["exercises"]?.encodedString().contains(#""rpe":6"#) == true)
        let ride = try Self.show(tools, ["draft": .string(next), "path": "/weeks/0/days/2/cycling/name"])
        #expect(ride["value"]?.stringValue == "Easy ride")

        // Two days on the date and no kind, or no day at all: the error names them.
        let unclear = Self.failure(tools, draft: draft, [["date": "2026-11-19", "path": "/note", "value": "x"]])
        #expect(unclear.contains("2 days on 2026-11-19: /weeks/0/days/1 (strength), /weeks/0/days/2 (ride)"))
        #expect(unclear.contains("sessionType"))
        let missing = Self.failure(tools, draft: draft, [["date": "2026-11-18", "path": "/note", "value": "x"]])
        #expect(missing.contains("No day on 2026-11-18"))
        let noRide = Self.failure(
            tools, draft: draft, [["date": "2026-11-16", "sessionType": "cycling", "path": "/note", "value": "x"]]
        )
        #expect(noRide.contains("No ride on 2026-11-16 in this draft. On that date: /weeks/0/days/0 (strength)."))

        // A revision's day by its id; a day the revision doesn't hold says where to find it.
        let revision = try Self.draft(tools, RevisionToolsTests.revision(days: [RevisionToolsTests.lighterMonday]))
        let noted = try tools.call("patch_plan", arguments: [
            "draft": .string(revision),
            "changes": [["dayId": .string(ExchangeFixture.plannedDayID), "path": "/note", "value": "Knee fine"]]
        ])
        let day = try Self.show(tools, [
            "draft": .string(try #require(noted["draft"]?.stringValue)), "dayId": .string(ExchangeFixture.plannedDayID)
        ])
        #expect(day["path"]?.stringValue == "/days/0")
        #expect(day["day"]?["note"]?.stringValue == "Knee fine")
        let other = Self.failure(tools, draft: revision, [["date": "2026-11-12", "path": "/note", "value": "x"]])
        #expect(other.contains("load_block loads every open day"))
    }

    // MARK: - Every failure

    @Test("Every failing change is named with the day it lies in, and the draft stays as it was")
    func sr_3570f66d_ak_sky7_patchNamesEveryFailure() throws {
        let tools = try Self.tools()
        let draft = try Self.draft(tools)
        let message = Self.failure(tools, draft: draft, [
            ["path": "/weeks/0/days/0/exercises/0/sets/0/rpe", "value": 6],
            ["path": "/weeks/0/days/2/exercises/0/sets/0/rpe", "value": 6],
            ["path": "/weeks/5/name", "value": "W6"]
        ])
        #expect(message.hasPrefix("2 of 3 changes failed:"))
        #expect(message.contains("2. /weeks/0/days/2/exercises/0/sets/0/rpe: The plan has no"))
        #expect(message.contains(
            "/weeks/0/days/2 is the ride 'Easy 30' on 2026-11-19; the strength day of that date is /weeks/0/days/1 (Squat)"
        ))
        #expect(message.contains("3. /weeks/5/name"))
        #expect(message.contains("Nothing was changed; draft \(draft) stays as it was."))
        #expect(!message.contains("1. /weeks/0/days/0"))

        // The first change, valid on its own, didn't land either.
        let value = try Self.show(tools, ["draft": .string(draft), "path": "/weeks/0/days/0/exercises/0/sets/0/rpe"])
        #expect(value["value"]?.doubleValue == 8)
    }

    // MARK: - Summary

    @Test("patch_plan's summary holds the touched days unless fullSummary is set or the block changes")
    func sr_3570f66d_ak_pp1v_patchSummaryScope() throws {
        let tools = try Self.tools()
        let draft = try Self.draft(tools)
        let checked = try tools.call("validate_plan", arguments: ["draft": .string(draft)])
        let change: JSONValue = [["date": "2026-11-23", "path": "/exercises/0/sets/1/rpe", "value": .number(7.5)]]
        let cut = try tools.call("patch_plan", arguments: ["draft": .string(draft), "changes": change])
        #expect(cut["summaryScope"]?["dates"] == ["2026-11-23"])
        let summary = try #require(cut["summary"])
        let days = ExchangeQueriesTests.objects(summary["context"]?["days"])
        #expect(days.map { $0["date"]?.stringValue } == ["2026-11-23"])
        #expect(ExchangeQueriesTests.objects(summary["context"]?["weeks"]).map { $0["weekStart"]?.stringValue }
            == ["2026-11-23"])
        #expect(ExchangeQueriesTests.objects(summary["rides"]).isEmpty)
        guard case .array(let muscleWeeks)? = summary["muscleWeeks"] else {
            Issue.record("No muscleWeeks")
            return
        }
        #expect(muscleWeeks.compactMap { $0["week"]?.stringValue } == ["W2"])
        // Errors and warnings stay whole, and the block's own figures too.
        #expect(cut["warnings"] == checked["warnings"])
        #expect(cut["errors"] == checked["errors"])
        #expect(summary["days"]?.intValue == 4)

        let full = try tools.call("patch_plan", arguments: [
            "draft": .string(draft), "changes": change, "fullSummary": true
        ])
        #expect(full["summaryScope"] == nil)
        #expect(ExchangeQueriesTests.objects(full["summary"]?["context"]?["days"]).count == 4)

        let renamed = try tools.call("patch_plan", arguments: [
            "draft": .string(draft), "changes": [["path": "/block/name", "value": "Winter 2"]]
        ])
        #expect(renamed["summaryScope"] == nil)
        #expect(ExchangeQueriesTests.objects(renamed["summary"]?["context"]?["days"]).count == 4)
        #expect(checked["summaryScope"] == nil)
    }

    // MARK: - show_draft

    @Test("show_draft gives an overview with each day's path, one day, one value or the whole plan")
    func sr_3570f66d_ak_xjfd_showDraft() throws {
        let tools = try Self.tools()
        let draft = try Self.draft(tools)
        let overview = try Self.show(tools, ["draft": .string(draft)])
        #expect(overview["kind"]?.stringValue == "block")
        #expect(overview["block"]?.stringValue == "Winter")
        guard case .array(let weeks)? = overview["weeks"] else {
            Issue.record("No weeks")
            return
        }
        #expect(weeks.compactMap { $0["name"]?.stringValue } == ["W1", "W2"])
        let days = ExchangeQueriesTests.objects(weeks.first?["days"])
        #expect(days.map { $0["path"]?.stringValue } == ["/weeks/0/days/0", "/weeks/0/days/1", "/weeks/0/days/2"])
        #expect(days.first?["weekday"]?.stringValue == "Mon")
        #expect(days.first?["name"]?.stringValue == "Squat")
        #expect(days.first?["sets"]?.intValue == 2)
        #expect(days.last?["kind"]?.stringValue == "ride")
        #expect(days.last?["name"]?.stringValue == "Easy 30")
        #expect(days.last?["minutes"]?.intValue == 30)
        #expect(days.last?["date"]?.stringValue == "2026-11-19")

        let monday = try Self.show(tools, ["draft": .string(draft), "date": "2026-11-23"])
        #expect(monday["path"]?.stringValue == "/weeks/1/days/0")
        #expect(monday["day"]?["exercises"] != nil)
        let name = try Self.show(tools, ["draft": .string(draft), "path": "/weeks/1/name"])
        #expect(name["value"]?.stringValue == "W2")
        let full = try Self.show(tools, ["draft": .string(draft), "full": true])
        #expect(full["plan"]?["block"]?["name"]?.stringValue == "Winter")
        #expect(throws: ExchangeError.self) { try Self.show(tools, ["draft": .string(draft), "path": "/weeks/9"]) }
    }
}
