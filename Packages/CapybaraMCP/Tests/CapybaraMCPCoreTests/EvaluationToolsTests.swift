import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #1117: a session, a week and the open points read in one call each, with what Claude
/// needs to judge them — every set against its plan, the sessions around, which week the app is
/// in — and arguments checked against each tool's schema.
@Suite("Evaluating a session and a week (#1117)")
struct EvaluationToolsTests {
    private static let trainedDayID = "DA100001-0000-4000-8000-000000000001"

    private static func tools(currentRules: Bool = false, now: Date = ExchangeFixture.now) throws -> CapybaraTools {
        let folder = try ExchangeFixture.makeFolder()
        if currentRules {
            let url = ExchangeFixture.contextFile(in: folder)
            let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(
                of: #""rulesVersion":2,"#, with: #""rulesVersion":\#(InterchangeWeeklySeries.currentRulesVersion),"#
            )
            try Data(text.utf8).write(to: url)
        }
        var tools = ExchangeFixture.tools(folder: folder)
        tools.now = { now }
        return tools
    }

    private static func array(_ value: JSONValue?) -> [JSONValue] {
        if case .array(let items)? = value { return items }
        return []
    }

    /// The rows of a `{columns, rows}` table as column → value.
    private static func objects(_ table: JSONValue?) -> [[String: JSONValue]] {
        ExchangeQueriesTests.objects(table)
    }

    // MARK: - session_review

    @Test("session_review lists every set against its plan, with the sessions before and after")
    func sr_db7ff7b7_ak_bhjy_sr_db7ff7b7_ak_z40w_sr_db7ff7b7_ak_ccyp_sets() throws {
        let answer = try Self.tools().call("session_review", arguments: ["day": .string(Self.trainedDayID)])
        let sets = Self.objects(answer["strength"]?["sets"])
        let squat = sets.filter { $0["exercise"]?.stringValue == "Squat" }
        #expect(squat.map { $0["set"]?.intValue } == [1, 2])
        #expect(squat.map { $0["plannedRpe"]?.doubleValue } == [7.5, 9])
        #expect(squat.map { $0["rpe"]?.doubleValue } == [7.5, 9])
        #expect(squat.map { $0["rpeDelta"]?.doubleValue } == [0, 0])
        #expect(squat.map { $0["kg"]?.doubleValue } == [140, 140])
        // Planned from the block's frozen 175 kg, each set fresh in an export of older rules.
        #expect(squat.map { $0["plannedKg"]?.doubleValue } == [139.5, 146.5])
        #expect(squat.map { $0["kgDelta"]?.doubleValue } == [0.5, -6.5])
        #expect(squat.last?["setsBefore"]?.intValue == 1)
        #expect(squat.last?["restSeconds"]?.intValue == 258)
        // The skipped pulldown set: planned, nothing done.
        let pulldown = sets.filter { $0["exercise"]?.stringValue == "Lat Pulldown" }
        #expect(pulldown.count == 2)
        #expect(pulldown.last?["plannedReps"]?.intValue == 10)
        #expect(pulldown.last?["reps"] == .null)

        let row = Self.objects(answer["strength"]?["exercises"]).first { $0["exercise"]?.stringValue == "Squat" }
        #expect(row?["estimateBeforeKg"]?.doubleValue == 160.3)
        #expect(row?["lastTime"]?.stringValue == "2026-09-07: 5 130kg@8, 5 130kg@8.5")

        #expect(answer["started"]?.stringValue == "18:02")
        #expect(answer["previousSession"]?["dayId"]?.stringValue == "DA100000-0000-4000-8000-000000000001")
        #expect(answer["previousSession"]?["daysBefore"]?.intValue == 56)
        #expect(answer["previousSession"]?["hoursBefore"]?.intValue == 1345)
        #expect(Self.objects(answer["before"]).isEmpty)
        let after = Self.objects(answer["after"])
        #expect(after.map { $0["date"]?.stringValue } == ["2026-11-09"])
        // An export of older rules says how it reads the sets.
        let notes = Self.array(answer["dataNotes"]).compactMap(\.stringValue)
        #expect(notes.contains { $0.contains("fresh") })
    }

    @Test("With rules that know the fatigue, a later set is planned lighter and measured with the sets before")
    func sr_db7ff7b7_ak_ccyp_setsWithFatigue() throws {
        let answer = try Self.tools(currentRules: true).call("session_review", arguments: ["day": .string(Self.trainedDayID)])
        let squat = Self.objects(answer["strength"]?["sets"]).filter { $0["exercise"]?.stringValue == "Squat" }
        let fresh = try #require(squat.last?["e1rmKg"]?.doubleValue)
        let measured = try #require(squat.last?["measuredKg"]?.doubleValue)
        #expect(measured > fresh)
        #expect((squat.last?["plannedKg"]?.doubleValue ?? 0) < 146.5)
        let notes = Self.array(answer["dataNotes"]).compactMap(\.stringValue)
        #expect(!notes.contains { $0.contains("fresh") })
    }

    @Test("A lighter row without RPE first: the first-set columns read the first work set")
    func sr_db7ff7b7_ak_n4mh_lighterRowFirst() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(
                of: #""plan":[[5,7.5,null,null,0],[5,9,null,null,1]]"#,
                with: #""plan":[[5,0,100,null,0],[5,7.5,null,null,0],[5,9,null,null,1]]"#
            )
            .replacingOccurrences(
                of: #""log":[[0,5,140,7.5,null,412,0],[1,7,140,9,null,670,0]]"#,
                with: #""log":[[0,5,100,null,null,300,0],[1,5,140,7.5,null,412,0],[2,7,140,9,null,670,0]]"#
            )
        #expect(text.contains("[5,0,100,null,0]") && text.contains("[0,5,100,null,null,300,0]"))
        try Data(text.utf8).write(to: url)
        let answer = try ExchangeFixture.tools(folder: folder)
            .call("session_review", arguments: ["day": .string(Self.trainedDayID)])
        let row = Self.objects(answer["strength"]?["exercises"]).first { $0["exercise"]?.stringValue == "Squat" }
        #expect(row?["firstSetRpePlan"]?.doubleValue == 7.5)
        #expect(row?["firstSetRpe"]?.doubleValue == 7.5)
        #expect(row?["firstSetRpeDelta"]?.doubleValue == 0)
        let ramp = Self.objects(answer["strength"]?["sets"]).first { $0["exercise"]?.stringValue == "Squat" }
        #expect(ramp?["plannedRpe"] == .null)
        #expect(ramp?["plannedKg"]?.doubleValue == 100)
        #expect(ramp?["kg"]?.doubleValue == 100)
    }

    // MARK: - week_details

    @Test("week_details takes the app's current week, next, a number, a name or a date, and sums the week up")
    func sr_65393363_ak_sjxk_weekArguments() throws {
        let tools = try Self.tools()
        func week(_ value: JSONValue) throws -> String? {
            try tools.call("week_details", arguments: ["week": value])["week"]?.stringValue
        }
        #expect(try week("current") == "W1")
        #expect(try week("next") == "W2")
        #expect(try week(.number(2)) == "W2")
        #expect(try week("2") == "W2")
        #expect(try week("W2") == "W2")
        #expect(try week("2026-11-10") == "W2")
        #expect(try tools.call("week_details", arguments: [:])["week"]?.stringValue == "W1")

        let totals = try tools.call("week_details", arguments: ["week": "W1"])["totals"]
        #expect(totals?["sessions"]?.intValue == 1)
        #expect(totals?["done"]?.intValue == 1)
        #expect(totals?["minutesTrained"]?.intValue == 62)
        #expect(totals?["strengthSetsPlanned"]?.intValue == 4)
        #expect(totals?["strengthSetsDone"]?.intValue == 3)
        let day = Self.array(try tools.call("week_details", arguments: ["week": "W1"])["days"]).first
        #expect(day?["findings"] == .array(["Lat Pulldown 1 of 2 sets"]))
    }

    @Test("A date outside every week of the block is refused")
    func sr_65393363_ak_sw15_dateOutsideTheBlock() throws {
        let tools = try Self.tools()
        #expect(throws: ExchangeError.self) { try tools.call("week_details", arguments: ["week": "2027-01-12"]) }
        #expect(throws: ExchangeError.self) { try tools.call("week_details", arguments: ["week": "2026-10-20"]) }
    }

    @Test("A planned day a closed block left behind is dropped, neither missed nor open")
    func sr_65393363_ak_sz4w_droppedDay() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.historyFile(in: folder)
        let dropped = #"{"id":"DA100000-0000-4000-8000-000000000002","date":"2026-09-09T00:00:00.000+02:00","#
            + #""iteration":0,"type":"strength","status":"planned","checksum":"2222333344445555","#
            + #""exercises":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","status":"planned","#
            + #""plan":[[5,8,null,null,0]]}]}"#
        let marker = #""log":[[0,5,130,8,null,300,0],[1,5,130,8.5,null,600,0]]}]}"#
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(marker))
        try Data(text.replacingOccurrences(of: marker, with: marker + "," + dropped).utf8).write(to: url)
        let week = try ExchangeFixture.tools(folder: folder)
            .call("week_details", arguments: ["block": "Summer strength", "week": "W1"])
        let days = Self.array(week["days"])
        #expect(days.count == 2)
        #expect(days.last?["shownStatus"]?.stringValue == "dropped")
        #expect(days.last?["findings"] == nil)
        #expect(week["totals"]?["dropped"]?.intValue == 1)
        #expect(week["totals"]?["missed"]?.intValue == 0)
        #expect(week["totals"]?["open"]?.intValue == 0)
        #expect(week["totals"]?["sessions"]?.intValue == 1)
    }

    // MARK: - Arguments

    @Test("An unknown argument is refused with the tool's arguments; a number for a text is read as text")
    func sr_65393363_ak_pqcz_argumentsAreChecked() throws {
        let tools = try Self.tools()
        #expect(throws: ExchangeError.self) { try tools.call("week_details", arguments: ["wek": "W2"]) }
        #expect(throws: ExchangeError.self) { try tools.call("session_review", arguments: ["day": ["x": 1]]) }
        #expect(try tools.call("week_details", arguments: ["week": .number(1)])["week"]?.stringValue == "W1")
        // A number too large for an integer is read as text, too, and names no week.
        #expect(throws: ExchangeError.self) { try tools.call("week_details", arguments: ["week": .number(1e19)]) }
    }

    // MARK: - attention

    @Test("attention: the trained day's finding before the questions, and a future day is no finding")
    func sr_5200117c_ak_tx8t_attentionOrder() throws {
        let items = Self.array(try Self.tools().call("export_status", arguments: [:])["attention"]?["items"])
        let kinds = items.compactMap { $0["kind"]?.stringValue }
        #expect(kinds == ["session", "wellbeing", "notebook"])
        #expect(items.first?["text"]?.stringValue?.contains("Lat Pulldown 1 of 2 sets") == true)
        #expect(!items.contains { $0["date"]?.stringValue == "2026-11-09" })
    }

    @Test("attention: a planned day that passed with nothing logged is raised as missed")
    func sr_5200117c_ak_fbht_attentionMissedDay() throws {
        let later = try #require(ExchangeDates.parse("2026-11-11T12:00:00.000+01:00"))
        let items = Self.array(try Self.tools(now: later).call("export_status", arguments: [:])["attention"]?["items"])
        let missed = items.first { $0["kind"]?.stringValue == "session" && $0["text"]?.stringValue?.contains("2026-11-09") == true }
        #expect(missed?["text"]?.stringValue?.contains("nothing logged") == true)
    }

    // MARK: - Testing round 2

    /// The squat of the trained day as three sets planned at RPE 8 and logged at 8, 9 and 9.5.
    private static func risingSquat(currentRules: Bool) throws -> CapybaraTools {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        var text = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(
                of: #""plan":[[5,7.5,null,null,0],[5,9,null,null,1]]"#,
                with: #""plan":[[5,8,null,null,0],[5,8,null,null,0],[5,8,null,null,0]]"#
            )
            .replacingOccurrences(
                of: #""log":[[0,5,140,7.5,null,412,0],[1,7,140,9,null,670,0]]"#,
                with: #""log":[[0,5,140,8,null,412,0],[1,5,140,9,null,670,0],[2,5,140,9.5,null,900,0]]"#
            )
        #expect(text.contains("[5,8,null,null,0],[5,8,null,null,0]") && text.contains("[2,5,140,9.5,null,900,0]"))
        if currentRules {
            text = text.replacingOccurrences(
                of: #""rulesVersion":2,"#, with: #""rulesVersion":\#(InterchangeWeeklySeries.currentRulesVersion),"#
            )
        }
        try Data(text.utf8).write(to: url)
        var tools = ExchangeFixture.tools(folder: folder)
        tools.now = { ExchangeFixture.now }
        return tools
    }

    @Test("An export without fatigue over the sets: a rise of about 0.5 RPE a set is no finding")
    func sr_5200117c_ak_v3v7_riseAllowance() throws {
        func findings(_ currentRules: Bool) throws -> [String] {
            let answer = try Self.risingSquat(currentRules: currentRules)
                .call("session_review", arguments: ["day": .string(Self.trainedDayID)])
            return Self.array(answer["findings"]).compactMap(\.stringValue)
        }
        // +0, +1, +1.5 over three sets: 1 RPE of it is what the older plan left out.
        #expect(!(try findings(false)).contains { $0.contains("Squat RPE rose") })
        // The app that plans later sets lighter meant the RPE to stay: the rise is a finding.
        #expect((try findings(true)).contains("Squat RPE rose to +1.5 over plan by the last set"))
    }

    @Test("The review's hint reads plannedKg by the export's rules and defines the ride's in-target count")
    func sr_5200117c_ak_hwb5_intervalMeasures() throws {
        func hint(_ currentRules: Bool) throws -> String {
            try Self.tools(currentRules: currentRules)
                .call("session_review", arguments: ["day": .string(Self.trainedDayID)])["hint"]?.stringValue ?? ""
        }
        #expect(try hint(false).contains("intervalsInTarget counts the intervals with at least 90 %"))
        #expect(try hint(false).contains("every set at the same kg"))
        #expect(try hint(true).contains("later sets lighter"))

        // The newest tempo ride with its first 20 minutes at 220 W against 240 W, 80 % in target
        // (an ERG interval 90 % in target is no longer short, #1140).
        let folder = try RideHistoryToolTests.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let text = try String(contentsOf: url, encoding: .utf8)
        let interval = #""avgPower":240,"avgHeartRate":150,"timeInTarget":{"power":0.9}}"#
        let short = #""avgPower":220,"avgHeartRate":150,"timeInTarget":{"power":0.8}}"#
        let first = try #require(text.range(of: interval))
        try Data(text.replacingCharacters(in: first, with: short).utf8).write(to: url)
        var tools = ExchangeFixture.tools(folder: folder)
        tools.now = { ExchangeDates.parse("2026-10-10T12:00:00.000+02:00") ?? Date() }
        let findings = Self.array(try tools.call("session_review", arguments: ["day": "2026-10-08"])["findings"])
            .compactMap(\.stringValue)
        #expect(findings.contains(
            "1 of 2 intervals averaged under 95 % of their target power (1 of 2 in target by the app's count)"
        ))
    }

    @Test("A block whose strength days moved off its training weekdays says where they lie now")
    func sr_65393363_ak_h12d_strengthDaysMoved() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let marker = #""status":"active","trainingWeekdays":[2],"#
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(marker))
        // The block's Monday days, planned on Fridays.
        try Data(text.replacingOccurrences(of: marker, with: #""status":"active","trainingWeekdays":[6],"#).utf8)
            .write(to: url)
        var tools = ExchangeFixture.tools(folder: folder)
        tools.now = { ExchangeFixture.now }
        let week = try tools.call("week_details", arguments: [:])
        #expect(week["strengthDaysOn"]?.stringValue == "Mon")
        #expect(week["trainingWeekdaysNote"]?.stringValue?.contains("moved") == true)
        // Days on their weekdays say nothing more.
        let plain = try Self.tools().call("week_details", arguments: [:])
        #expect(plain["strengthDaysOn"] == nil)
    }

    @Test("plan_days lists the open days as plan rows and only counts the trained ones")
    func sr_65393363_ak_v3zz_planDays() throws {
        let tools = try Self.tools()
        let answer = try tools.call("plan_days", arguments: [:])
        let weeks = Self.array(answer["weeks"])
        #expect(weeks.compactMap { $0["name"]?.stringValue } == ["W1", "W2"])
        let trained = Self.array(weeks.first?["days"])
        #expect(trained.isEmpty)
        #expect(weeks.first?["otherDays"]?.intValue == 1)
        let planned = Self.array(weeks.last?["days"])
        let open = try #require(planned.first)
        #expect(open["dayId"]?.stringValue == ExchangeFixture.plannedDayID)
        #expect(open["checksum"]?.stringValue == "0123456789abcdef")
        #expect(open["date"]?.stringValue == "2026-11-09")
        // The sets read back as the plan format's slots.
        let exercises = Data(try #require(open["exercises"]).encodedString().utf8)
        let slots = try JSONDecoder().decode([InterchangePlan.Slot].self, from: exercises)
        #expect(slots.first?.exerciseId?.uuidString == "C0FFEE00-0000-4000-8000-000000000001")
        #expect(slots.first?.sets.map(\.reps) == [5, 5])
        #expect(slots.first?.sets.map(\.rpe) == [7, 7])
        #expect(slots.first?.sets.first?.weight == nil)

        let narrowed = try tools.call("plan_days", arguments: ["from": "2026-11-03", "to": "2026-11-30"])
        #expect(Self.array(narrowed["weeks"]).compactMap { $0["name"]?.stringValue } == ["W2"])
        #expect(throws: ExchangeError.self) { try tools.call("plan_days", arguments: ["from": "soon"]) }
    }

    @Test("plan_days and week_details give each open main-lift set without weight the kg the app plans")
    func sr_65393363_ak_hd5q_plannedKgInPlanDaysAndWeek() throws {
        // The planned W2 Monday: 2 × 5 squat at RPE 7 against the block's frozen 175 kg.
        func kgs(_ tools: CapybaraTools) throws -> (planDays: [Double?], week: String?, history: [Double?]) {
            let weeks = Self.array(try tools.call("plan_days", arguments: [:])["weeks"])
            let days = Self.array(weeks.last?["days"])
            let open = try #require(days.first)
            let sets = Self.array(Self.array(open["exercises"]).first?["sets"])
            let week = try tools.call("week_details", arguments: ["week": "W2"])
            let squat = Self.array(Self.array(week["days"]).first?["exercises"]).first
            let history = try tools.call("exercise_history", arguments: [
                "exercise": "Squat", "from": "2026-11-09", "to": "2026-11-09"
            ])
            let historySets = Self.array(Self.array(history["days"]).first?["planned"])
            return (sets.map { $0["plannedKg"]?.doubleValue }, squat?["plannedKg"]?.stringValue,
                    historySets.map { $0["plannedKg"]?.doubleValue })
        }
        func plain(_ value: Double) -> String {
            value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
        }
        // An export of older rules plans every set at the same kg.
        var curve = LoadCurve.standard
        curve.fatigue = 0
        let fresh = try #require(WeightSuggestion.range(oneRM: 175, reps: 5, targetRPE: 7, curve: curve)?.mid)
        let old = try kgs(try Self.tools())
        #expect(old.planDays == [fresh, fresh])
        #expect(old.history == old.planDays)
        #expect(old.week == "2× \(plain(fresh))")

        // Today's rules plan the second set lighter.
        let current = try kgs(try Self.tools(currentRules: true))
        let first = try #require(current.planDays.first ?? nil)
        let second = try #require(current.planDays.last ?? nil)
        #expect(second < first)
        #expect(current.history == current.planDays)
        #expect(current.week == "\(plain(first)), \(plain(second))")

        // A set with its own weight carries none, and a week of only such sets no plannedKg.
        let trained = try Self.tools().call("week_details", arguments: ["week": "W1"])
        let lat = Self.array(Self.array(trained["days"]).first?["exercises"]).last
        #expect(lat?["exercise"]?.stringValue == "Lat Pulldown")
        #expect(lat?["plannedKg"] == nil)
    }

    @Test("A week plan's summary shows the whole week after it and names a day moved past the block's end")
    func sr_e3cf02d9_ak_pnb8_weekAfterPlan() throws {
        let result = try Self.tools().call("validate_plan", arguments: ["plan": ExchangeFixture.weekPlan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        let summary = try #require(result["summary"])
        let week = Self.objects(summary["weekAfter"])
        #expect(week.map { $0["date"]?.stringValue } == ["2026-11-11"])
        #expect(week.first?["weekday"]?.stringValue == "Wed")
        #expect(week.first?["movedFrom"]?.stringValue == "2026-11-09")
        #expect(week.first?["kind"]?.stringValue == "strength")
        let past = Self.array(summary["pastBlockEnd"]).compactMap(\.stringValue)
        #expect(past.first?.hasPrefix("2026-11-11 lies after the block's last day (2026-11-09)") == true, "\(past)")
        // Nothing else of the block is still planned before it.
        #expect(summary["context"]?["lastSessions"]?["plannedStrength"] == nil)
    }
}
