import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #1075: `validate_plan` adds `summary.context`, the numbers around a plan — weeks with
/// hard and free days and their planned load against the last four weeks, the days the plan
/// writes, heavy legs next to a hard ride, the days since the last session, and the main lifts in
/// kg — and never turns them into a warning. The fixture's running block with an FTP of 280 W,
/// its planned W2 Monday (2026-11-09) squatting at RPE 8.5, four weeks of training load (100, 100,
/// 200, 200; the last one not over at the export), an imported ride on 2026-11-01 and a running squat estimate of 180.1 ± 4 kg.
@Suite("Plan context in numbers (#1075)")
struct PlanContextToolsTests {

    private typealias Cell = InterchangeTrainingLoad.Cell

    private static let plannedRideID = "DA100001-0000-4000-8000-000000000003"

    /// A hard ride in watts: 10 minutes easy, 20 minutes at 275 W.
    private static let hardRide: JSONValue = [
        "name": "Threshold 20",
        "segments": [
            ["name": "Warm-up", "seconds": 600, "mode": "free", "power": [140, 160]],
            ["name": "Threshold", "seconds": 1200, "mode": "erg", "power": [270, 280]]
        ]
    ]

    private static func squat(_ sets: Int, reps: Int = 5, rpe: Double) -> JSONValue {
        [
            "exerciseId": .string(ExchangeFixture.squatID),
            "sets": .array(Array(repeating: ["reps": .number(Double(reps)), "rpe": .number(rpe)], count: sets))
        ]
    }

    private static let latPulldown: JSONValue = [
        "exerciseId": .string(ExchangeFixture.latPulldownID),
        "sets": [["reps": 10, "rpe": 8, "weight": 60], ["reps": 10, "rpe": 8, "weight": 60]]
    ]

    private static func day(_ day: Int) -> String {
        "2026-11-\(day)T00:00:00.000+01:00"
    }

    /// A block from Tuesday 2026-11-10: a hard ride on the day after the running block's heavy
    /// Monday, a squat day on Thursday, a heavy squat on Sunday before a hard ride on Monday
    /// (across the week), a light squat on Wednesday.
    private static let blockPlan: JSONValue = [
        "format": "capybara.plan", "formatVersion": 1, "createdBy": "Claude",
        "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
        "block": ["name": "Winter", "trainingWeekdays": [1, 2, 3, 4, 5],
                  "startOneRepMaxes": [["exerciseId": .string(ExchangeFixture.squatID), "valueKg": 190]]],
        "weeks": [
            ["name": "W1", "days": [
                ["date": .string(day(10)), "sessionType": "cycling", "cycling": hardRide],
                ["date": .string(day(12)), "exercises": [squat(3, rpe: 8), latPulldown]],
                ["date": .string(day(15)), "exercises": [squat(1, rpe: 8.5)]]
            ]],
            ["name": "W2", "days": [
                ["date": .string(day(16)), "sessionType": "cycling", "cycling": hardRide],
                ["date": .string(day(18)), "exercises": [squat(2, rpe: 7)]]
            ]]
        ]
    ]

    // MARK: - Folder

    private static func loadWeek(_ start: String, total: Int) -> [Cell] {
        [.string(start), .int(total), .int(0), .int(total), .int(1), .int(0), .int(0), .int(40), .int(40), .int(0)]
    }

    private static var trainingLoad: InterchangeTrainingLoad {
        InterchangeTrainingLoad(
            weeks: [
                loadWeek("2026-10-12T00:00:00.000+02:00", total: 100), loadWeek("2026-10-19T00:00:00.000+02:00", total: 100),
                loadWeek("2026-10-26T00:00:00.000+01:00", total: 200), loadWeek("2026-11-02T00:00:00.000+01:00", total: 200)
            ],
            blocks: nil,
            sessions: [
                [.string("2026-11-01T09:00:00.000+01:00"), .string("AC710000-0000-4000-8000-000000000003"),
                 .string("ride"), .int(1), .int(120), .int(60), .string("power"), .null],
                [.string("2026-11-02T18:00:00.000+01:00"), .string("DA100001-0000-4000-8000-000000000001"),
                 .string("strength"), .int(0), .int(62), .int(80), .string("sessionRPE"), .double(10)]
            ]
        )
    }

    private static let standing = #"""
    "focus":{"standing":[{"exerciseId":"C0FFEE00-0000-4000-8000-000000000001","name":"Squat","unit":"kg",
      "now":180.1,"nowBand":4,"nowSessions":3,"nowDate":"2026-11-02T19:00:00.000+01:00"}],"weeks":[]},
    """#

    /// A planned hard ride on Wednesday of the running block's W2.
    private static let plannedRide = #"{"id":"\#(plannedRideID)","date":"2026-11-11T00:00:00.000+01:00","#
        + #""iteration":0,"type":"cycling","status":"planned","checksum":"1111222233334444","#
        + #""cycling":{"name":"Threshold 20","segments":[{"name":"Warm-up","seconds":600,"mode":"free","power":[140,160]},"#
        + #"{"name":"Threshold","seconds":1200,"mode":"erg","power":[270,280]}]}}"#

    /// The fixture with FTP, training load, the squat estimate and a heavy W2 Monday; with
    /// `plannedRide` also the hard ride on W2's Wednesday. The fixture's export is of old rules
    /// (version 2); `currentRules` writes it with today's, which know the fatigue per set (#1091).
    /// `staleSquat` leaves the squat estimate without a measured day in the last six weeks (#1140).
    private static func tools(
        withPlannedRide: Bool = false, currentRules: Bool = false, staleSquat: Bool = false
    ) throws -> CapybaraTools {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let load = String(decoding: try JSONEncoder().encode(trainingLoad), as: UTF8.self)
        var text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            .replacingOccurrences(of: #""name":"Alex"}"#, with: #""name":"Alex","power":{"thresholdWatts":280}}"#)
            .replacingOccurrences(of: #""plan":[[5,7,null,null,0],[5,7,null,null,0]]"#,
                                  with: #""plan":[[5,8.5,null,null,0],[5,8.5,null,null,0]]"#)
            .replacingOccurrences(of: #""blocks":["#, with: standing + #""trainingLoad":"# + load + #","blocks":["#)
        if staleSquat { text = text.replacingOccurrences(of: #""nowSessions":3,"#, with: #""nowSessions":0,"#) }
        if currentRules {
            text = text.replacingOccurrences(
                of: #""rulesVersion":2,"#, with: #""rulesVersion":\#(InterchangeWeeklySeries.currentRulesVersion),"#
            )
            #expect(text.contains(#""rulesVersion":\#(InterchangeWeeklySeries.currentRulesVersion),"#))
        }
        if withPlannedRide {
            let marker = #"[5,8.5,null,null,0]]}]}"#
            text = text.replacingOccurrences(of: marker, with: marker + "," + plannedRide)
        }
        #expect(text.contains("thresholdWatts") && text.contains("[5,8.5,") && text.contains("nowBand"))
        #expect(!withPlannedRide || text.contains(plannedRideID))
        try Data(text.utf8).write(to: url)
        return ExchangeFixture.tools(folder: folder)
    }

    private static func context(_ plan: JSONValue, tools: CapybaraTools) throws -> JSONValue {
        let result = try tools.call("validate_plan", arguments: ["plan": plan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        return try #require(result["summary"]?["context"])
    }

    private static func objects(_ table: JSONValue?) -> [[String: JSONValue]] {
        ExchangeQueriesTests.objects(table)
    }

    // MARK: - Tests

    @Test("A block plan's weeks and days carry sessions, hard and free days, minutes and load against four weeks")
    func sr_e3cf02d9_ak_zdws_weeksAndDays() throws {
        let context = try Self.context(Self.blockPlan, tools: try Self.tools())

        let recent = try #require(context["recentWeeklyLoad"])
        // The week of 2026-11-02 wasn't over when the export was written and stays out.
        #expect(recent["weeks"]?.intValue == 3)
        #expect(recent["from"]?.stringValue == "2026-10-12")
        #expect(recent["to"]?.stringValue == "2026-10-26")
        #expect(recent["meanLoad"]?.doubleValue == 133.3)

        let weeks = Self.objects(context["weeks"])
        #expect(weeks.map { $0["weekStart"]?.stringValue } == ["2026-11-09", "2026-11-16"])
        // Week 1: the running block's Monday and the plan's ride, squat day and Sunday.
        #expect(weeks.first?["planWeeks"]?.stringValue == "W1")
        #expect(weeks.first?["sessions"]?.intValue == 4)
        #expect(weeks.first?["hardDays"]?.intValue == 4)
        #expect(weeks.first?["heavyLiftDays"]?.intValue == 3)
        #expect(weeks.first?["freeDays"]?.intValue == 3)
        let rideLoad = try #require(weeks.first?["rideLoad"]?.doubleValue)
        #expect(abs(rideLoad - 40.2) < 0.2)
        let change = try #require(weeks.first?["vsRecentPercent"]?.intValue)
        #expect((-46 ... -44).contains(change))
        // Week 2: a hard ride and a light squat day.
        #expect(weeks.last?["sessions"]?.intValue == 2)
        #expect(weeks.last?["hardDays"]?.intValue == 1)
        #expect(weeks.last?["freeDays"]?.intValue == 5)

        // Only the plan's days, each with what it counts: no timing medians, so 3 minutes a set.
        let days = Self.objects(context["days"])
        #expect(days.map { $0["date"]?.stringValue } == ["2026-11-10", "2026-11-12", "2026-11-15", "2026-11-16", "2026-11-18"])
        try #require(days.count == 5)
        let thursday = days[1]
        #expect(thursday["kind"]?.stringValue == "strength")
        #expect(thursday["name"]?.stringValue == "Squat")
        #expect(thursday["sets"]?.intValue == 5)
        #expect(thursday["hardSets"]?.intValue == 5)
        #expect(thursday["minutes"]?.intValue == 15)
        #expect(thursday["load"]?.doubleValue == 20)
        #expect(thursday["hard"]?.stringValue == "legs")
        #expect(thursday["heavyLift"]?.intValue == 1)
        #expect(days[0]["kind"]?.stringValue == "ride")
        #expect(days[0]["minutes"]?.intValue == 30)
        #expect(days[0]["hard"]?.stringValue == "ride")
        #expect(days[0]["heavyLift"] == .null)
        #expect(days[4]["hard"] == .null)
        #expect(days[4]["heavyLift"] == .null)
        #expect(context["medianSessionMinutes"]?.intValue == 62)
    }

    @Test("A heavy bench day is a heavy-lift day only, a ride of 160 minutes a hard day that pairs with nothing")
    func sr_e3cf02d9_ak_zdws_hardAndHeavyLiftDays() throws {
        let benchID = "C0FFEE00-0000-4000-8000-000000000004"
        let tools = try Self.tools()
        let url = ExchangeFixture.contextFile(in: tools.folder.url)
        let lat = #"["C0FFEE00-0000-4000-8000-000000000003","Lat Pulldown","accessory""#
        let latShares = #""C0FFEE00-0000-4000-8000-000000000003":{"lats_upper_back""#
        let text = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: lat, with: #"["\#(benchID)","Bench Press","main_lift","reps","loaded",null,null,"#
                + #""Main Lifts",null,null,1],"# + lat)
            .replacingOccurrences(of: latShares, with: #""\#(benchID)":{"chest":0.6,"triceps":0.25,"shoulders":0.15},"#
                + latShares)
        #expect(text.contains("Bench Press") && text.contains(#""chest":0.6"#))
        try Data(text.utf8).write(to: url)

        // Tuesday a long easy ride, Thursday bench at RPE 8, after the running block's heavy Monday.
        let longRide: JSONValue = [
            "name": "Long ride",
            "segments": [
                ["name": "Easy", "seconds": 4800, "mode": "free", "power": [140, 160]],
                ["name": "Easy", "seconds": 4800, "mode": "free", "power": [140, 160]]
            ]
        ]
        let bench: JSONValue = [
            "exerciseId": .string(benchID),
            "sets": .array(Array(repeating: ["reps": 5, "rpe": 8], count: 3))
        ]
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "createdBy": "Claude",
            "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
            "block": ["name": "Winter", "trainingWeekdays": [3, 5],
                      "startOneRepMaxes": [["exerciseId": .string(benchID), "valueKg": 100]]],
            "weeks": [["name": "W1", "days": [
                ["date": .string(Self.day(10)), "sessionType": "cycling", "cycling": longRide],
                ["date": .string(Self.day(12)), "exercises": [bench]]
            ]]]
        ]
        let context = try Self.context(plan, tools: tools)
        let week = try #require(Self.objects(context["weeks"]).first)
        // Monday (heavy legs) and the long Tuesday are hard; Monday and Thursday are heavy-lift days.
        #expect(week["hardDays"]?.intValue == 2)
        #expect(week["heavyLiftDays"]?.intValue == 2)
        let days = Self.objects(context["days"])
        try #require(days.count == 2)
        #expect(days[0]["hard"]?.stringValue == "long")
        #expect(days[0]["minutes"]?.intValue == 160)
        #expect(days[0]["heavyLift"] == .null)
        #expect(days[1]["hard"] == .null)
        #expect(days[1]["heavyLift"]?.intValue == 1)
        // A long ride is no hard ride next to the heavy Monday.
        #expect(context["legsAndHardRide"] == nil)
    }

    @Test("Heavy legs next to a hard ride are listed across week and block boundaries, without a warning")
    func sr_e3cf02d9_ak_gd2r_legsAndHardRide() throws {
        let tools = try Self.tools()
        let result = try tools.call("validate_plan", arguments: ["plan": Self.blockPlan])
        let pairs = Self.objects(result["summary"]?["context"]?["legsAndHardRide"])
        let found: [[JSONValue?]] = pairs.map {
            [$0["legsDate"], $0["legsFrom"], $0["rideDate"], $0["rideFrom"], $0["rideDaysAfterLegs"]]
        }
        // The running block's Monday before the plan's ride, and the plan's Sunday before its Monday;
        // Thursday's squat lies two days after the ride and doesn't pair.
        let expected: [[JSONValue?]] = [
            ["2026-11-09", "planned", "2026-11-10", "plan", 1],
            ["2026-11-15", "plan", "2026-11-16", "plan", 1]
        ]
        #expect(found == expected)
        #expect(pairs.first?["legs"]?.stringValue == "Squat")
        let warnings = result["warnings"]?.encodedString() ?? ""
        #expect(!warnings.contains("2026-11-16") && !warnings.lowercased().contains("hard ride"))

        // Without a hard ride nearby there is no pair.
        let plain = try tools.call("validate_plan", arguments: ["plan": ExchangeFixture.validBlockPlan])
        #expect(plain["summary"]?["context"]?["legsAndHardRide"] == nil)
    }

    @Test("A main lift trained only through a variation keeps its 1RM row, and the variation's sets name it")
    func sr_e3cf02d9_ak_r6pn_variationCountsForLift() throws {
        let text = ExchangeFixture.validBlockPlan.encodedString()
            .replacingOccurrences(of: ExchangeFixture.squatID, with: ExchangeFixture.pausedSquatID)
        let plan = try JSONValue.decode(Data(text.utf8))
        let context = try Self.context(plan, tools: try Self.tools())
        let lifts = Self.objects(context["oneRepMaxes"])
        #expect(lifts.map { $0["lift"]?.stringValue } == ["Squat"])
        #expect(lifts.first?["via"]?.stringValue == "Paused Squat")
        let sets = Self.objects(context["mainLiftSets"])
        #expect(!sets.isEmpty)
        #expect(sets.allSatisfy { $0["lift"]?.stringValue == "Paused Squat" && $0["countsFor"]?.stringValue == "Squat" })
    }

    @Test("A block plan shows the start 1RM against the estimate, each main-lift set in kg and the days since")
    func sr_e3cf02d9_ak_jm6n_mainLiftsInKg() throws {
        let context = try Self.context(Self.blockPlan, tools: try Self.tools())

        let lifts = Self.objects(context["oneRepMaxes"])
        #expect(lifts.count == 1)
        #expect(lifts.first?["lift"]?.stringValue == "Squat")
        #expect(lifts.first?["startKg"]?.doubleValue == 190)
        #expect(lifts.first?["startFrom"]?.stringValue == "plan")
        #expect(lifts.first?["estimateKg"]?.doubleValue == 180.1)
        #expect(lifts.first?["bandKg"]?.doubleValue == 4)
        #expect(lifts.first?["differencePercent"]?.doubleValue == 5.5)
        #expect(lifts.first?["withinBand"]?.boolValue == false)

        // Only main lifts, equal sets as one line, weights as the app suggests them from 190 kg.
        let sets = Self.objects(context["mainLiftSets"])
        #expect(sets.count == 3)
        #expect(sets.allSatisfy { $0["lift"]?.stringValue == "Squat" })
        let expected = WeightSuggestion.range(oneRM: 190, reps: 5, targetRPE: 8)?.mid
        #expect(sets.first?["sets"]?.intValue == 3)
        #expect(sets.first?["reps"]?.intValue == 5)
        #expect(sets.first?["rpe"]?.doubleValue == 8)
        #expect(sets.first?["kg"]?.doubleValue == expected)
        #expect(sets.first?["date"]?.stringValue == "2026-11-12")
        #expect(sets.last?["kg"]?.doubleValue == WeightSuggestion.range(oneRM: 190, reps: 5, targetRPE: 7)?.mid)

        // The last strength session (the trained Monday) and the last ride (imported) before Tuesday.
        #expect(context["lastSessions"]?["strength"]?["date"]?.stringValue == "2026-11-02")
        #expect(context["lastSessions"]?["strength"]?["daysBefore"]?.intValue == 8)
        #expect(context["lastSessions"]?["ride"]?["date"]?.stringValue == "2026-11-01")
        #expect(context["lastSessions"]?["ride"]?["daysBefore"]?.intValue == 9)
    }

    @Test("A stale estimate is marked in a block plan's and a revision's 1RM rows, a revision against the frozen 1RM")
    func sr_e3cf02d9_ak_sz74_staleEstimates() throws {
        let stale = try Self.tools(staleSquat: true)
        let context = try Self.context(Self.blockPlan, tools: stale)
        let lift = try #require(Self.objects(context["oneRepMaxes"]).first)
        #expect(lift["lastMeasured"]?.stringValue == "2026-11-02")
        #expect(lift["stale"]?.boolValue == true)
        #expect(context["staleEstimates"]?.stringValue == "Squat last measured 2026-11-02 (3 days): the estimate rests on old sets.")

        // The squat measured in the last six weeks: the day, no mark.
        let recent = try Self.context(Self.blockPlan, tools: try Self.tools())
        let recentLift = try #require(Self.objects(recent["oneRepMaxes"]).first)
        #expect(recentLift["lastMeasured"]?.stringValue == "2026-11-02")
        #expect(recentLift["stale"] == .null)
        #expect(recent["staleEstimates"] == nil)

        // A revision of the planned Monday: the block's frozen 175 kg against the estimate.
        let revision = RevisionToolsTests.revision(days: [[
            "dayId": .string(ExchangeFixture.plannedDayID), "checksum": .string(ExchangeFixture.plannedDayChecksum),
            "exercises": [Self.squat(3, rpe: 8)]
        ]])
        let revised = try Self.context(revision, tools: stale)
        let frozen = try #require(Self.objects(revised["oneRepMaxes"]).first)
        #expect(frozen["lift"]?.stringValue == "Squat")
        #expect(frozen["startKg"]?.doubleValue == 175)
        #expect(frozen["startFrom"]?.stringValue == "block")
        #expect(frozen["estimateKg"]?.doubleValue == 180.1)
        #expect(frozen["stale"]?.boolValue == true)
        #expect(revised["staleEstimates"]?.stringValue?.hasPrefix("Squat last measured 2026-11-02") == true)
    }

    @Test("With rules that know the fatigue, a later main-lift set at the same RPE is planned lighter")
    func sr_8d9c897d_ak_kgz8_setWeightsCountTheSetsBefore() throws {
        func thursday(_ tools: CapybaraTools) throws -> [[String: JSONValue]] {
            Self.objects(try Self.context(Self.blockPlan, tools: tools)["mainLiftSets"])
                .filter { $0["date"]?.stringValue == "2026-11-12" }
        }
        // 3 × 5 @ RPE 8 from 190 kg: each set after the sets before it, one line per weight.
        let current = try thursday(try Self.tools(currentRules: true))
        let expected = (0..<3).map { WeightSuggestion.range(oneRM: 190, reps: 5, targetRPE: 8, priorSets: $0)?.mid }
        #expect(current.count == 3)
        #expect(current.map { $0["kg"]?.doubleValue } == expected)
        #expect(current.allSatisfy { $0["sets"]?.intValue == 1 })
        #expect(expected == [154, 151, 148])

        // An export of older rules: every set fresh, as the app that wrote it planned them.
        let old = try thursday(try Self.tools())
        #expect(old.count == 1)
        #expect(old.first?["sets"]?.intValue == 3)
        #expect(old.first?["kg"]?.doubleValue == WeightSuggestion.range(
            oneRM: 190, reps: 5, targetRPE: 8, curve: LoadCurve(slope: 0, fatigue: 0)
        )?.mid)
    }

    @Test("Issue #1117: lighter rows without RPE show their kg, tire nothing, and ramp-ups that do are named")
    func sr_e3cf02d9_ak_r2m3_lighterRowsBeforeTheWorkSets() throws {
        func squat(_ sets: [JSONValue]) -> JSONValue {
            ["exerciseId": .string(ExchangeFixture.squatID), "sets": .array(sets)]
        }
        let plan: JSONValue = [
            "format": "capybara.plan", "formatVersion": 1, "createdBy": "Claude",
            "basedOnExportAt": "2026-11-03T20:15:00.000+01:00",
            "block": ["name": "Winter", "trainingWeekdays": [5, 6, 7],
                      "startOneRepMaxes": [["exerciseId": .string(ExchangeFixture.squatID), "valueKg": 190]]],
            "weeks": [["name": "W1", "days": [
                // Two lighter rows, then two work sets.
                ["date": .string(Self.day(12)), "exercises": [squat([
                    ["reps": 5, "weight": 100], ["reps": 3, "weight": 130], ["reps": 5, "rpe": 8], ["reps": 5, "rpe": 8]
                ])]],
                // A ramp-up written with an RPE: it counts as a set before.
                ["date": .string(Self.day(13)), "exercises": [squat([["reps": 5, "rpe": 6], ["reps": 5, "rpe": 9]])]],
                // A row without RPE as heavy as the work set.
                ["date": .string(Self.day(14)), "exercises": [squat([["reps": 5, "weight": 160], ["reps": 5, "rpe": 8]])]]
            ]]]
        ]
        let context = try Self.context(plan, tools: try Self.tools(currentRules: true))
        let thursday = Self.objects(context["mainLiftSets"]).filter { $0["date"]?.stringValue == "2026-11-12" }
        #expect(thursday.map { $0["kg"]?.doubleValue } == [
            100, 130,
            WeightSuggestion.range(oneRM: 190, reps: 5, targetRPE: 8, priorSets: 0)?.mid,
            WeightSuggestion.range(oneRM: 190, reps: 5, targetRPE: 8, priorSets: 1)?.mid
        ])
        #expect(thursday.prefix(2).allSatisfy { $0["rpe"] == .null })

        let note = try #require(context["rampRowsNote"]?.stringValue)
        #expect(note.contains("Squat on 2026-11-13 (1 row)"))
        #expect(note.contains("Squat on 2026-11-14 (1 row, work set 154 kg)"))
        #expect(!note.contains("2026-11-12"))
    }

    @Test("A revision and a week plan count their weeks with the block's untouched days")
    func sr_e3cf02d9_ak_tqvn_revisionAndWeekPlan() throws {
        let tools = try Self.tools(withPlannedRide: true)

        // The revision moves the heavy Monday to Tuesday, the day before the untouched ride.
        let revision = RevisionToolsTests.revision(days: [[
            "dayId": .string(ExchangeFixture.plannedDayID), "checksum": .string(ExchangeFixture.plannedDayChecksum),
            "date": "2026-11-10T00:00:00.000+01:00", "exercises": [Self.squat(3, rpe: 8.5)]
        ]])
        let revised = try Self.context(revision, tools: tools)
        let weeks = Self.objects(revised["weeks"])
        #expect(weeks.map { $0["weekStart"]?.stringValue } == ["2026-11-09"])
        #expect(weeks.first?["sessions"]?.intValue == 2)
        #expect(weeks.first?["hardDays"]?.intValue == 2)
        #expect(weeks.first?["freeDays"]?.intValue == 5)
        let pairs = Self.objects(revised["legsAndHardRide"])
        let found: [[JSONValue?]] = pairs.map { [$0["legsDate"], $0["legsFrom"], $0["rideDate"], $0["rideFrom"]] }
        let expected: [[JSONValue?]] = [["2026-11-10", "plan", "2026-11-11", "planned"]]
        #expect(found == expected)
        // The block's frozen 1RM of 175 kg.
        let sets = Self.objects(revised["mainLiftSets"])
        #expect(sets.count == 1)
        #expect(sets.first?["week"]?.stringValue == "W2")
        #expect(sets.first?["kg"]?.doubleValue == WeightSuggestion.range(oneRM: 175, reps: 5, targetRPE: 8.5)?.mid)

        // The week plan moves the same Monday to Tuesday as it is.
        var weekPlan = ExchangeFixture.weekPlan
        if case .object(var members) = weekPlan {
            members["days"] = [[
                "dayId": .string(ExchangeFixture.plannedDayID), "checksum": .string(ExchangeFixture.plannedDayChecksum),
                "date": "2026-11-10T00:00:00.000+01:00"
            ]]
            weekPlan = .object(members)
        }
        let result = try tools.call("validate_plan", arguments: ["plan": weekPlan])
        #expect(result["valid"]?.boolValue == true, "\(result)")
        // The pair is a number, not a finding: the same warnings as without the ride next to it.
        let alone = try Self.tools().call("validate_plan", arguments: ["plan": weekPlan])
        #expect(result["warnings"] == alone["warnings"])
        let alonePairs = Self.objects(alone["summary"]?["context"]?["legsAndHardRide"])
        #expect(alonePairs.isEmpty)
        let moved = try #require(result["summary"]?["context"])
        #expect(Self.objects(moved["weeks"]).first?["sessions"]?.intValue == 2)
        let days = Self.objects(moved["days"])
        #expect(days.map { $0["date"]?.stringValue } == ["2026-11-10"])
        #expect(days.first?["sets"]?.intValue == 2)
        #expect(days.first?["hard"]?.stringValue == "legs")
        #expect(Self.objects(moved["legsAndHardRide"]).count == 1)
        #expect(moved["mainLiftSets"] == nil)
    }
}
