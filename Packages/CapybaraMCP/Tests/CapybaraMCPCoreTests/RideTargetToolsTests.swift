import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #1062: `week_details` and `validate_plan` show each ride's target in watts and the last
/// ride of the same workout, so whoever plans reads the watts before a ride is ridden. The rides
/// of `RideHistoryToolTests` (the own "Tempo 2 × 20" ridden at 240 W, last on 2026-10-08), an FTP
/// of 280 W and a planned tempo ride at +6 % on 2026-10-15.
@Suite("Ride targets in watts (#1062)")
struct RideTargetToolsTests {

    private static let plannedTempo = #"{"id":"DA200000-0000-4000-8000-000000000099","date":"2026-10-15T00:00:00.000+02:00","#
        + #""iteration":0,"type":"cycling","status":"planned","#
        + #""cycling":{"name":"Tempo 2 × 20","segments":[],"templateId":"custom-tempo","scalePercent":6}}"#

    private static func makeFolder() throws -> URL {
        let folder = try RideHistoryToolTests.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: url, encoding: .utf8)
        let changed = text
            .replacingOccurrences(of: #""name":"Alex"}"#, with: #""name":"Alex","power":{"thresholdWatts":280}}"#)
        // The planned ride goes after the last ridden one of the autumn block.
        let marker = #"DA200000-0000-4000-8000-000000000007""#
        guard let range = changed.range(of: marker),
              let dayEnd = Self.endOfDay(in: changed, from: range.upperBound) else {
            Issue.record("no ride 7 in the fixture")
            return folder
        }
        var withPlanned = changed
        withPlanned.insert(contentsOf: "," + plannedTempo, at: dayEnd)
        #expect(withPlanned.contains("power\":{\"thresholdWatts\":280}"))
        try Data(withPlanned.utf8).write(to: url)
        return folder
    }

    /// The index after the closing brace of the day object that `start` lies in.
    private static func endOfDay(in text: String, from start: String.Index) -> String.Index? {
        // The day opened before its id; count braces from there.
        guard let open = text[..<start].lastIndex(of: "{") else { return nil }
        var depth = 0
        var index = open
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return text.index(after: index) }
            default: break
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func rides(_ week: JSONValue) -> [JSONValue] {
        guard case .array(let days)? = week["days"] else { return [] }
        return days.compactMap { $0["ride"] }.filter { $0 != .null }
    }

    @Test("week_details gives each ride its highest target and the last ride of the same workout before it")
    func sr_65393363_ak_d5gr_rideTargets() throws {
        let tools = ExchangeFixture.tools(folder: try Self.makeFolder())
        let week = try tools.call("week_details", arguments: ["block": "B10C0003", "week": "W1"])
        let rides = Self.rides(week)
        let planned = try #require(rides.first { $0["templateId"]?.stringValue == "custom-tempo" && $0["riddenMinutes"] == nil })
        // 85–90 % of 280 W, +6 %, rounded to 5 W: above the 240 W ridden.
        let watts = try #require(planned["targetW"]?.intValue)
        #expect(watts > 250)
        #expect(planned["scalePercent"]?.intValue == 6)
        #expect(planned["lastRidden"] == ["2026-10-08", 240])
        #expect((planned["changePercent"]?.doubleValue ?? 0) > 3)
        #expect(planned["jump"]?.boolValue == true)

        // A ridden ride: its own segments against the ride of that workout before it.
        let ridden = rides.filter { $0["riddenMinutes"] != nil && $0["templateId"]?.stringValue == "custom-tempo" }
        #expect(ridden.map { $0["targetW"]?.intValue } == [240, 240])
        #expect(ridden.first?["lastRidden"] == ["2026-09-24", 240])
        #expect(ridden.last?["lastRidden"] == ["2026-10-01", 240])
        #expect(ridden.last?["changePercent"]?.doubleValue == 0)
        #expect(ridden.last?["jump"] == nil)

        // A free ride compares with nothing.
        let free = try #require(rides.first { $0["name"]?.stringValue == "Free ride" })
        #expect(free["targetW"]?.intValue == 160)
        #expect(free["lastRidden"] == nil)
    }

    @Test("validate_plan lists each ride with week, date, target, own percentage and the last ride")
    func sr_b584e197_ak_gc1x_summaryRides() throws {
        let folder = try Self.makeFolder()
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
                     "cycling": ["templateId": "custom-tempo", "scalePercent": 6]]
                ]]
            ]
        ]
        let result = try ExchangeFixture.tools(folder: folder).call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        let summary = try #require(result["summary"])
        #expect(summary["rides"]?["columns"] == .array(
            ["week", "date", "name", "targetW", "scalePercent", "lastRiddenDate", "lastRiddenW", "changePercent"]
        ))
        guard case .array(let rows)? = summary["rides"]?["rows"], rows.count == 1, case .array(let row) = rows[0] else {
            Issue.record("no ride in the summary: \(summary)")
            return
        }
        #expect(row[0] == "W1")
        #expect(row[1] == "2026-11-18")
        #expect(row[2] == "Tempo 2 × 20")
        #expect((row[3].intValue ?? 0) > 250)
        #expect(row[4] == 6)
        #expect(row[5] == "2026-10-08")
        #expect(row[6] == 240)
        #expect((row[7].doubleValue ?? 0) > 3)
        // The jump also comes back as a warning.
        #expect(result["warnings"]?.encodedString().contains("rideTargetJump") == true)

        // Without rides the summary has none.
        let plain = try ExchangeFixture.tools(folder: folder)
            .call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(plain["summary"]?["rides"] == nil)
    }
}
