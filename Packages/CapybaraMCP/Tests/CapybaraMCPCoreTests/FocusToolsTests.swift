import CapybaraMCPCore
import Foundation
import Testing

@Suite("Focus (#658)")
struct FocusToolsTests {
    private static let squat = ExchangeFixture.squatID

    /// A focus section as the app writes it: squat to build (goal 190, floor 170) or limited, two
    /// strength sessions a week; squat now 180.1 (this week), best 182.5 (September).
    private static func section(stance: String = "build") -> String {
        let entry = stance == "limited"
            ? #"{"exerciseId":"\#(squat)","stance":"limited","note":"Knie"}"#
            : #"{"exerciseId":"\#(squat)","stance":"build","goal":{"value":190},"floor":170}"#
        return #"""
        "focus":{"current":{"appliedAt":"2026-11-01T10:00:00.000+01:00","createdBy":"Claude",
          "focus":{"note":"Kniebeuge nach oben","lifts":[\#(entry)],"weekly":[{"measure":"strengthSessions","minimum":2}]}},
         "standing":[{"exerciseId":"\#(squat)","name":"Squat","unit":"kg","now":180.1,
          "nowDate":"2026-11-02T19:00:00.000+01:00","nowRecent":true,"best":182.5,"bestDate":"2026-09-07T19:00:00.000+02:00"}],
         "weeks":[{"start":"2026-10-26T00:00:00.000+01:00","rideHours":0,"rides":0,"strengthSessions":2},
          {"start":"2026-11-02T00:00:00.000+01:00","rideHours":0,"rides":0,"strengthSessions":1}]},
        """#
    }

    /// The fixture folder, with the focus section in the context file unless `focus` is nil.
    private func tools(focus: String? = section()) throws -> CapybaraTools {
        let folder = try ExchangeFixture.makeFolder()
        if let focus {
            let url = ExchangeFixture.contextFile(in: folder)
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            guard let range = text.range(of: #""blocks":["#) else {
                Issue.record("No blocks in the context file")
                return ExchangeFixture.tools(folder: folder)
            }
            try Data(text.replacingCharacters(in: range, with: focus + #""blocks":["#).utf8).write(to: url)
        }
        return ExchangeFixture.tools(folder: folder)
    }

    /// The members of a JSON array (empty for anything else).
    private static func items(_ value: JSONValue?) -> [JSONValue] {
        if case .array(let items)? = value { return items }
        return []
    }

    private static func focusPlan(_ lifts: JSONValue) -> JSONValue {
        [
            "format": "capybara.plan", "formatVersion": 1, "kind": "focus", "createdBy": "Claude",
            "focus": ["lifts": lifts]
        ]
    }

    @Test("focus reads the current focus and compares it with the figures like the app")
    func sr_65393363_ak_rvpv_standing() throws {
        let result = try tools().call("focus", arguments: [:])
        #expect(result["current"]?["appliedAt"]?.stringValue == "2026-11-01")
        #expect(result["current"]?["note"]?.stringValue == "Kniebeuge nach oben")
        let entry = Self.items(result["entries"]).first
        #expect(entry?["name"]?.stringValue == "Squat")
        #expect(entry?["stance"]?.stringValue == "build")
        #expect(entry?["now"]?.doubleValue == 180.1)
        #expect(entry?["best"]?.doubleValue == 182.5)
        #expect(entry?["toGoal"]?.doubleValue == 9.9)
        #expect(entry?["belowFloor"] == nil)
        let weekly = Self.items(result["weekly"]).first
        #expect(weekly?["measure"]?.stringValue == "strengthSessions")
        #expect(weekly?["metWeeks"]?.intValue == 1)
        #expect(weekly?["decidedWeeks"]?.intValue == 11)
        #expect(weekly?["thisWeek"]?["state"]?.stringValue == "open")
        guard case .array(let rows)? = result["figures"]?["rows"] else {
            Issue.record("no figures")
            return
        }
        #expect(rows.count == 1)
        guard case .array(let weeks)? = result["weeks"]?["rows"] else {
            Issue.record("no weeks")
            return
        }
        #expect(weeks.count == 2)
    }

    @Test("Issue #708: the running 1RM estimate shows in profile and as now in focus")
    func sr_65393363_ak_rvpv_runningEstimate() throws {
        let estimated = Self.section().replacingOccurrences(
            of: #""nowRecent":true,"#,
            with: #""nowRecent":true,"nowBand":3.2,"nowSessions":5,"recent":181,"#
                + #""recentDate":"2026-10-28T19:00:00.000+01:00","#
        )
        let profile = try tools(focus: estimated).call("profile", arguments: [:])
        let row = ExchangeQueriesTests.objects(profile["oneRepMaxEstimates"]).first
        #expect(row?["exercise"]?.stringValue == "Squat")
        #expect(row?["kg"]?.doubleValue == 180.1)
        #expect(row?["bandKg"]?.doubleValue == 3.2)
        #expect(row?["sessionsIn6Weeks"]?.intValue == 5)
        #expect(row?["lastMeasured"]?.stringValue == "2026-11-02")

        let focus = try tools(focus: estimated).call("focus", arguments: [:])
        let entry = Self.items(focus["entries"]).first
        #expect(entry?["now"]?.doubleValue == 180.1)
        #expect(entry?["nowBand"]?.doubleValue == 3.2)
        #expect(entry?["toGoal"]?.doubleValue == 9.9)

        // An export from before has no estimate: no table, and now stays the stated value.
        #expect(try tools().call("profile", arguments: [:])["oneRepMaxEstimates"] == nil)
        #expect(Self.items(try tools().call("focus", arguments: [:])["entries"]).first?["nowBand"] == nil)
    }

    /// The section with a running squat estimate of `now` kg ± 3.2 behind `sessions` measured days
    /// of the last six weeks, last measured on 2026-11-02.
    private static func estimated(now: Double, sessions: Int) -> String {
        section()
            .replacingOccurrences(of: #""now":180.1,"#, with: #""now":\#(now),"#)
            .replacingOccurrences(of: #""nowRecent":true,"#, with: #""nowRecent":\#(sessions > 0),"#
                + #""nowBand":3.2,"nowSessions":\#(sessions),"#)
    }

    @Test("An estimate without a measured day in six weeks is stale in profile and plan_days, a block 1RM above it marked")
    func sr_65393363_ak_dqnv_staleEstimateInProfileAndPlanDays() throws {
        let staleTools = try tools(focus: Self.estimated(now: 170, sessions: 0))
        let profile = try staleTools.call("profile", arguments: [:])
        let row = ExchangeQueriesTests.objects(profile["oneRepMaxEstimates"]).first
        // 2026-11-02 to the fixture's Thursday.
        #expect(row?["ageDays"]?.intValue == 3)
        #expect(profile["staleEstimates"]?.stringValue
            == "Squat last measured 2026-11-02 (3 days): the estimate rests on old sets.")

        // The running block froze the squat at 175 kg, above 170 + 3.2.
        let planDays = try staleTools.call("plan_days", arguments: [:])
        let lift = Self.items(planDays["block"]?["blockOneRepMaxes"]).first
        #expect(lift?["valueKg"]?.doubleValue == 175)
        #expect(lift?["estimateKg"]?.doubleValue == 170)
        #expect(lift?["bandKg"]?.doubleValue == 3.2)
        #expect(lift?["lastMeasured"]?.stringValue == "2026-11-02")
        #expect(lift?["stale"]?.boolValue == true)
        #expect(lift?["aboveEstimate"]?.boolValue == true)
        #expect(planDays["oneRepMaxHint"]?.stringValue?.contains("exerciseAdjustments") == true)

        // A recent estimate the block 1RM lies within: nothing to point out.
        let recentTools = try tools(focus: Self.estimated(now: 180.1, sessions: 3))
        #expect(try recentTools.call("profile", arguments: [:])["staleEstimates"] == nil)
        let recent = try recentTools.call("plan_days", arguments: [:])
        let recentLift = Self.items(recent["block"]?["blockOneRepMaxes"]).first
        #expect(recentLift?["estimateKg"]?.doubleValue == 180.1)
        #expect(recentLift?["stale"] == nil)
        #expect(recentLift?["aboveEstimate"] == nil)
        #expect(recent["oneRepMaxHint"] == nil)
    }

    @Test("A goal reached only on a stale estimate says so with the estimate's date")
    func sr_65393363_ak_bng7_goalReachedOnStaleEstimate() throws {
        // Goal 190 kg; the estimate of 191 kg has no measured day in the last six weeks.
        let stale = try tools(focus: Self.estimated(now: 191, sessions: 0)).call("focus", arguments: [:])
        let entry = Self.items(stale["entries"]).first
        #expect(entry?["toGoal"]?.doubleValue == 0)
        #expect(entry?["nowDate"]?.stringValue == "2026-11-02")
        #expect(entry?["reachedOnStaleEstimate"]?.boolValue == true)
        #expect(stale["hint"]?.stringValue?.contains("reachedOnStaleEstimate") == true)

        // Reached on a recent estimate, or not reached: no such mark.
        let recent = try tools(focus: Self.estimated(now: 191, sessions: 2)).call("focus", arguments: [:])
        #expect(Self.items(recent["entries"]).first?["reachedOnStaleEstimate"] == nil)
        #expect(recent["hint"] == nil)
        let short = try tools(focus: Self.estimated(now: 180, sessions: 0)).call("focus", arguments: [:])
        #expect(Self.items(short["entries"]).first?["reachedOnStaleEstimate"] == nil)
    }

    @Test("Issue #712: the running FTP estimate shows in profile")
    func sr_65393363_ak_rvpv_thresholdEstimate() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let estimate = #""profile":{"thresholdEstimate":{"watts":207,"low":196,"high":218,"floorWatts":193,"#
            + #""heartRateWatts":207.3,"heartRateBand":11.2,"rides":9,"thresholdHeartRate":165,"#
            + #""thresholdHeartRateAssumed":true,"aerobicHeartRate":132,"aerobicWatts":133,"proposedWatts":195,"#
            + #""carriedFrom":"2026-08-01T10:00:00.000+02:00","thresholdHeartRateSource":"learned","#
            + #""thresholdHeartRateRide":"2026-10-03T09:00:00.000+02:00","#
            + #""segments":[{"date":"2026-11-05T18:00:00.000+01:00","seconds":960,"watts":181.2,"heartRate":155}]},"#
        let range = try #require(text.range(of: #""profile":{"#))
        try Data(text.replacingCharacters(in: range, with: estimate).utf8).write(to: url)
        let power = try ExchangeFixture.tools(folder: folder).call("profile", arguments: [:])["power"]
        let shown = power?["estimate"]
        #expect(shown?["watts"]?.intValue == 207)
        #expect(shown?["low"]?.intValue == 196)
        #expect(shown?["high"]?.intValue == 218)
        #expect(shown?["floorWatts"]?.intValue == 193)
        #expect(shown?["fromHeartRateWatts"]?.doubleValue == 207.3)
        #expect(shown?["bandWatts"]?.doubleValue == 11.2)
        #expect(shown?["thresholdHeartRateAssumed"] == .bool(true))
        #expect(shown?["aerobicWatts"]?.intValue == 133)
        #expect(shown?["proposedWatts"]?.intValue == 195)
        #expect(shown?["segments"] == nil)
        // Issue #736: carried over a gap, the LTHR learned from a hard ride.
        #expect(shown?["carriedFrom"]?.stringValue == "2026-08-01")
        #expect(shown?["thresholdHeartRateSource"]?.stringValue == "learned")
        #expect(shown?["thresholdHeartRateRide"]?.stringValue == "2026-10-03")
        // An export from before has no estimate.
        #expect(try tools(focus: nil).call("profile", arguments: [:])["power"]?["estimate"] == nil)
    }

    @Test("Issue #1146: a focus waiting for its start day shows it, and the focus in force until then")
    func sr_1bb88f9c_ak_z9kd_waitingFocus() throws {
        let entry = #"{"exerciseId":"\#(Self.squat)","stance":"build","goal":{"value":190},"floor":170}"#
        let waiting = Self.section().replacingOccurrences(
            of: #""focus":{"note":"Kniebeuge nach oben","#,
            with: #""focus":{"note":"Kniebeuge nach oben","from":"2026-11-16T00:00:00.000+01:00","#
        ).replacingOccurrences(
            of: #""standing":["#,
            with: #""inForce":{"appliedAt":"2026-09-01T10:00:00.000+02:00","createdBy":"Claude","#
                + #""focus":{"note":"Halten","lifts":[\#(entry)]}},"standing":["#
        )
        let result = try tools(focus: waiting).call("focus", arguments: [:])
        #expect(result["current"]?["from"]?.stringValue == "2026-11-16")
        #expect(result["current"]?["begun"]?.boolValue == false)
        #expect(result["inForce"]?["note"]?.stringValue == "Halten")
        #expect(result["inForce"]?["appliedAt"]?.stringValue == "2026-09-01")
        // Once the start day has come, even in an export written before it, nothing waits any more.
        let started = try tools(focus: waiting.replacingOccurrences(of: "2026-11-16T", with: "2026-11-04T"))
            .call("focus", arguments: [:])
        #expect(started["current"]?["begun"]?.boolValue == true)
        #expect(started["inForce"] == nil)
        // Without a start day neither shows.
        let plain = try tools().call("focus", arguments: [:])
        #expect(plain["current"]?["from"] == nil)
        #expect(plain["inForce"] == nil)
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "kind": "focus", "createdBy": "Claude",
            "focus": [
                "from": "2026-11-16T00:00:00.000+01:00",
                "lifts": [["exerciseId": .string(Self.squat), "stance": "build"]]
            ]
        ]
        let validated = try tools().call("validate_plan", arguments: ["plan": plan])
        #expect(validated["summary"]?["startsOn"]?.stringValue == "2026-11-16")
    }

    @Test("Issue #1146: a start day before today warns and stays valid")
    func sr_1bb88f9c_ak_by50_startInThePast() throws {
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "kind": "focus", "createdBy": "Claude",
            "focus": [
                "from": "2026-11-01T00:00:00.000+01:00",
                "lifts": [["exerciseId": .string(Self.squat), "stance": "build"]]
            ]
        ]
        let result = try tools().call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true)
        let codes = Self.items(result["warnings"]).compactMap { $0["code"]?.stringValue }
        #expect(codes.contains("focusStartInPast"))
    }

    @Test("Without a focus section focus says how to get one")
    func sr_65393363_ak_rvpv_missingSection() throws {
        let result = try tools(focus: nil).call("focus", arguments: [:])
        #expect(result["note"]?.stringValue?.contains("Export now") == true)
    }

    @Test("A focus file validates against the main lifts and the current focus")
    func sr_b584e197_ak_wb19_validateFocus() throws {
        let plan = Self.focusPlan([["exerciseId": .string(Self.squat), "stance": "limited", "note": "Knie"]])
        let result = try tools().call("validate_plan", arguments: ["plan": plan])
        #expect(result["kind"]?.stringValue == "focus")
        #expect(result["valid"]?.boolValue == true)
        let changed = Self.items(result["summary"]?["changedEntries"])
        #expect(changed.first?["from"]?.stringValue == "build")
        #expect(changed.first?["to"]?.stringValue == "limited")
        #expect(result["draft"]?.stringValue != nil)
    }

    @Test("A variation in the focus is an error")
    func sr_b584e197_ak_wb19_variationRejected() throws {
        let plan = Self.focusPlan([["exerciseId": .string(ExchangeFixture.pausedSquatID), "stance": "build"]])
        let result = try tools().call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == false)
        let codes = Self.items(result["errors"]).compactMap { $0["code"]?.stringValue }
        #expect(codes.contains("focusNotMainLift"))
    }

    @Test("A block plan gets hints where it doesn't fit the focus, and stays valid")
    func sr_b584e197_ak_wb19_blockPlanHints() throws {
        let result = try tools(focus: Self.section(stance: "limited"))
            .call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(result["valid"]?.boolValue == true)
        let codes = Self.items(result["warnings"]).compactMap { $0["code"]?.stringValue }
        #expect(codes.contains("focusLimitedPlannedHeavy"))
        #expect(codes.contains("focusWeeklyGoalShort"))

        let plain = try tools(focus: nil).call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        let plainCodes = Self.items(plain["warnings"]).compactMap { $0["code"]?.stringValue }
        #expect(!plainCodes.contains { $0.hasPrefix("focus") })
    }
}
