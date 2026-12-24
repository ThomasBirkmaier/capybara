import CapybaraMCPCore
import Foundation
import Testing

/// Issue #1072: `session_review`, one session against its plan.
@Suite("session_review (#1072)")
struct SessionReviewToolsTests {
    private static let trainedDayID = "DA100001-0000-4000-8000-000000000001"

    /// The fixture folder with a focus section (squat estimate 180.1 ± 3.9) and the summer day
    /// lasting 50 minutes.
    private static func folder() throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let contextURL = ExchangeFixture.contextFile(in: folder)
        let focus = #""focus":{"standing":[{"exerciseId":"\#(ExchangeFixture.squatID)","name":"Squat","unit":"kg","#
            + #""now":180.1,"nowBand":3.9,"nowSessions":3}],"weeks":[]},"#
        let context = try String(contentsOf: contextURL, encoding: .utf8)
            .replacingOccurrences(of: #""blocks":["#, with: focus + #""blocks":["#)
        try Data(context.utf8).write(to: contextURL)
        let historyURL = ExchangeFixture.historyFile(in: folder)
        let history = try String(contentsOf: historyURL, encoding: .utf8).replacingOccurrences(
            of: #""startedAt":"2026-09-07T18:00:00.000+02:00","#,
            with: #""startedAt":"2026-09-07T18:00:00.000+02:00","durationSeconds":3000,"#
        )
        try Data(history.utf8).write(to: historyURL)
        return folder
    }

    private static func review(_ day: String?, folder: URL? = nil) throws -> JSONValue {
        let arguments: JSONValue = day.map { ["day": .string($0)] } ?? [:]
        return try ExchangeFixture.tools(folder: folder ?? Self.folder()).call("session_review", arguments: arguments)
    }

    /// The exercise table's row for `name`, as column → value.
    private static func row(_ answer: JSONValue, _ name: String) -> [String: JSONValue] {
        let table = answer["strength"]?["exercises"]
        guard case .array(let columns)? = table?["columns"], case .array(let rows)? = table?["rows"] else { return [:] }
        for case .array(let cells) in rows where cells.first?.stringValue == name {
            return Dictionary(
                zip(columns.compactMap(\.stringValue), cells).map { ($0, $1) }, uniquingKeysWith: { first, _ in first }
            )
        }
        return [:]
    }

    @Test("A strength day: sets planned and done, first-set RPE against plan, e1RM next to the estimate, length")
    func sr_db7ff7b7_ak_j56j_strength() throws {
        let answer = try Self.review(Self.trainedDayID)
        #expect(answer["date"]?.stringValue == "2026-11-02")
        #expect(answer["block"]?.stringValue == "Autumn strength")
        #expect(answer["strength"]?["durationMinutes"]?.doubleValue == 62)
        #expect(answer["strength"]?["usualMinutes"]?.doubleValue == 50)
        let squat = Self.row(answer, "Squat")
        #expect(squat["planned"]?.stringValue == "5@7.5, 5@9+")
        #expect(squat["done"]?.stringValue == "5 140kg@7.5, 7 140kg@9")
        #expect(squat["plannedSets"]?.intValue == 2)
        #expect(squat["doneSets"]?.intValue == 2)
        #expect(squat["firstSetRpePlan"]?.doubleValue == 7.5)
        #expect(squat["firstSetRpe"]?.doubleValue == 7.5)
        #expect(squat["firstSetRpeDelta"]?.doubleValue == 0)
        #expect((squat["bestE1rmKg"]?.doubleValue ?? 0) > 140)
        // The estimate as of that day (review finding mcp 11), not today's 180.1 of the focus.
        #expect(squat["estimateKg"]?.doubleValue == 170.8)
        #expect(squat["estimateBandKg"]?.doubleValue == 8.1)
        let pulldown = Self.row(answer, "Lat Pulldown")
        #expect(pulldown["plannedSets"]?.intValue == 2)
        #expect(pulldown["doneSets"]?.intValue == 1)
        #expect(pulldown["estimateKg"] == .null)
        #expect(answer["findings"] == .array(["Lat Pulldown 1 of 2 sets"]))
    }

    @Test("A ride: minutes, time in target, turn-down, brake, skipped segments, RPE and note")
    func sr_db7ff7b7_ak_rfzz_ride() throws {
        let answer = try Self.review("2026-10-08", folder: RideHistoryToolTests.makeFolder())
        let ride = answer["ride"]
        #expect(ride?["name"]?.stringValue == "Tempo 2 × 20")
        #expect(ride?["plannedMinutes"]?.intValue == 65)
        #expect(ride?["riddenMinutes"]?.doubleValue == 65)
        #expect(ride?["inTarget%"]?.doubleValue == 90)
        #expect(ride?["intervalsInTarget"]?.stringValue == "2/2")
        #expect(ride?["brakeW"]?.intValue == -10)
        #expect(ride?["turnedDownPercent"] == nil)
        #expect(ride?["skippedSegments"] == nil)
        #expect(ride?["rpe"]?.doubleValue == 7)
        #expect(ride?["note"]?.stringValue == "Ride 7")
        #expect(answer["strength"] == nil)
        #expect(answer["findings"] == .array(["heart-rate brake -10 W"]))
    }

    @Test("Every move of the efforts by hand is named with its interval, percentage and watts")
    func sr_db7ff7b7_ak_rfzz_effortsByHand() throws {
        // A first tap before the first interval, corrected before it began, then up for the second.
        let folder = try RideHistoryToolTests.makeFolder(efforts: #"""
            {"segmentIndex":0,"atSecond":60,"percent":0,"effortPercent":-10,"effortSegments":[1,3]},
            {"segmentIndex":0,"atSecond":300,"percent":0,"effortPercent":-5,"effortSegments":[1,3]},
            {"segmentIndex":2,"atSecond":1900,"percent":0,"effortPercent":5,"effortSegments":[3]}
            """#)
        let answer = try Self.review("2026-10-08", folder: folder)
        let moved = "-5 % from interval 1 of 2 (240 → 230 W), then +5 % from interval 2 of 2 (240 → 250 W)"
        #expect(answer["ride"]?["effortsByHand"]?.stringValue == moved)
        #expect(answer["ride"]?["targetW"]?.intValue == 240)
        #expect(answer["ride"]?["brakeW"] == nil)

        // Back to the plan before anything was ridden differently is nothing to tell.
        let undone = try RideHistoryToolTests.makeFolder(efforts: #"""
            {"segmentIndex":0,"atSecond":60,"percent":0,"effortPercent":-5,"effortSegments":[1,3]},
            {"segmentIndex":0,"atSecond":300,"percent":0,"effortPercent":0,"effortSegments":[1,3]}
            """#)
        #expect(try Self.review("2026-10-08", folder: undone)["ride"]?["effortsByHand"] == nil)
    }

    @Test("A day's findings name the efforts moved by hand")
    func sr_db7ff7b7_ak_rfzz_effortsFinding() throws {
        let folder = try RideHistoryToolTests.makeFolder(efforts: #"""
            {"segmentIndex":2,"atSecond":1900,"percent":0,"effortPercent":-10,"effortSegments":[3]}
            """#)
        #expect(try Self.review("2026-10-08", folder: folder)["findings"] == .array([
            "efforts moved by hand: -10 % from interval 2 of 2 (240 → 215 W)"
        ]))
    }

    @Test("Without a day: the newest trained session, with the session before it")
    func sr_db7ff7b7_ak_bft7_newest() throws {
        let answer = try Self.review(nil)
        #expect(answer["dayId"]?.stringValue == Self.trainedDayID)
        #expect(answer["previousSession"]?["date"]?.stringValue == "2026-09-07")
        #expect(answer["previousSession"]?["daysBefore"]?.intValue == 56)
    }

    @Test("By date; an unknown id or a date without a session is an error that says what to pass")
    func sr_db7ff7b7_ak_r178_byDate() throws {
        #expect(try Self.review("2026-11-02")["dayId"]?.stringValue == Self.trainedDayID)
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        #expect(throws: ExchangeError.self) {
            try tools.call("session_review", arguments: ["day": "DA100001-0000-4000-8000-0000000000FF"])
        }
        #expect(throws: ExchangeError.self) { try tools.call("session_review", arguments: ["day": "2026-11-04"]) }
        #expect(throws: ExchangeError.self) { try tools.call("session_review", arguments: ["day": "Monday"]) }
    }
}
