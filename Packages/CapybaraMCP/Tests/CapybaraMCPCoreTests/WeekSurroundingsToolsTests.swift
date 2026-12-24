import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #1071: `week_details` shows the days around a week from any block, what else lies in it
/// and what was missed before it; `ride_history` says what came before a ride and how to read a
/// turned-down ride; `training_load` says that form is load. The week asked for is W2 of a running
/// block (Mon 2026-11-09 to Sun 2026-11-15); "now" is Thursday 2026-11-05 noon, as everywhere.
@Suite("Days around a week and reading hints (#1071)")
struct WeekSurroundingsToolsTests {

    private static let legDayID = "DA500000-0000-4000-8000-000000000008"

    private static func strengthDay(
        _ number: Int, day: String, status: String, exercise: String = ExchangeFixture.squatID, logged: Bool
    ) -> String {
        let id = String(format: "DA500000-0000-4000-8000-%012d", number)
        let log = logged ? #","log":[[0,5,150,8,null,300,0],[1,5,150,8.5,null,600,0]]"# : ""
        let started = logged ? #","startedAt":"\#(day)T18:00:00.000+01:00","durationSeconds":3600"# : ""
        return #"{"id":"\#(id)","date":"\#(day)T00:00:00.000+01:00","iteration":0,"type":"strength","#
            + #""status":"\#(status)"\#(started),"exercises":[{"exerciseId":"\#(exercise)","status":"planned","#
            + #""plan":[[5,8,null,null,0],[5,8,null,null,0]]\#(log)}]}"#
    }

    private static func plannedRide(_ id: String, day: String, name: String) -> String {
        #"{"id":"\#(id)","date":"\#(day)T00:00:00.000+01:00","iteration":0,"type":"cycling","status":"planned","#
            + #""cycling":{"name":"\#(name)","segments":[{"name":"Z2","seconds":3600,"mode":"erg","power":[150,160],"#
            + #""ergWatts":155}]}}"#
    }

    /// The running block (W1 with a skipped, an open, a trained upper-body and a trained leg day;
    /// W2 with a strength day and a ride) and the next block starting on Monday 2026-11-16.
    private static func blocks(withLeftovers: Bool) -> String {
        let week1 = [
            strengthDay(3, day: "2026-11-03", status: "skipped", logged: false),
            // With leftovers: logged on Wednesday but not finished.
            strengthDay(4, day: "2026-11-04", status: "planned", logged: withLeftovers),
            strengthDay(5, day: "2026-11-05", status: "completed", exercise: ExchangeFixture.latPulldownID, logged: true),
            strengthDay(8, day: "2026-11-08", status: "completed", logged: true)
        ]
        let week2 = [
            strengthDay(9, day: "2026-11-09", status: "planned", logged: false),
            plannedRide("DA500000-0000-4000-8000-000000000011", day: "2026-11-11", name: "Tempo 40")
        ]
        let next = plannedRide("DA600000-0000-4000-8000-000000000016", day: "2026-11-16", name: "Endurance 60")
        func cycle(_ id: String, _ name: String, _ days: [String]) -> String {
            #"{"id":"\#(id)","name":"\#(name)","iterations":1,"isRoot":true,"# + ExchangeFixture.progression
                + #","days":[\#(days.joined(separator: ","))]}"#
        }
        let running = #"{"id":"B10C0005-0000-4000-8000-000000000001","name":"Autumn strength","#
            + #""startDate":"2026-11-02T00:00:00.000+01:00","createdAt":"2026-10-26T19:00:00.000+01:00","#
            + #""status":"active","trainingWeekdays":[2],"cycles":["#
            + cycle("C1C10005-0000-4000-8000-000000000001", "W1", week1) + ","
            + cycle("C1C10005-0000-4000-8000-000000000002", "W2", week2) + "]}"
        let following = #"{"id":"B10C0006-0000-4000-8000-000000000001","name":"Winter bike","#
            + #""startDate":"2026-11-16T00:00:00.000+01:00","createdAt":"2026-10-30T19:00:00.000+01:00","#
            + #""status":"planning","trainingWeekdays":[2],"cycles":["#
            + cycle("C1C10006-0000-4000-8000-000000000001", "W1", [next]) + "]}"
        let closed = #"{"id":"B10C0004-0000-4000-8000-000000000001","name":"Stopped block","#
            + #""startDate":"2026-10-26T00:00:00.000+01:00","createdAt":"2026-10-20T19:00:00.000+01:00","#
            + #""status":"closed","trainingWeekdays":[2],"cycles":["#
            + cycle("C1C10004-0000-4000-8000-000000000001", "W2", [
                strengthDay(6, day: "2026-11-02", status: "planned", logged: false)
            ]) + "]}"
        return (withLeftovers ? closed + "," : "") + running + "," + following
    }

    /// A run on the Saturday before the week, a commute ride inside it, and one far away.
    private static let activities = #"""
    "activities":[
     ["AC750000-0000-4000-8000-000000000001","2026-10-20T07:00:00.000+02:00","run","Far away",1800,1850,5.1,40,null,null,150,165,null,400,"file"],
     ["AC750000-0000-4000-8000-000000000002","2026-11-07T09:00:00.000+01:00","run","Samstagslauf",2700,2800,8.0,60,null,null,148,166,null,600,"file"],
     ["AC750000-0000-4000-8000-000000000003","2026-11-12T07:30:00.000+01:00","ride","Pendeln",1500,1600,9.5,40,140,300,120,140,80,250,"file"]],
    """#

    private static func makeFolder(withLeftovers: Bool = false) throws -> URL {
        let folder = try ExchangeFixture.makeFolder(withHistory: false)
        var text = ExchangeFixture.context.replacingOccurrences(
            of: ExchangeFixture.autumnBlock, with: blocks(withLeftovers: withLeftovers)
        )
        text = ExchangeFixture.addingActivities(text, rows: activities)
        let load = InterchangeTrainingLoad(
            weeks: nil, blocks: nil,
            sessions: [[
                .string("2026-11-08T18:00:00.000+01:00"), .string(legDayID), .string("strength"), .int(0),
                .int(60), .int(95), .string("sessionRPE"), .double(110)
            ]]
        )
        let json = String(decoding: try JSONEncoder().encode(load), as: UTF8.self)
        text = text.replacingOccurrences(of: #""blocks":["#, with: #""trainingLoad":"# + json + #","blocks":["#)
        try Data(text.utf8).write(to: ExchangeFixture.contextFile(in: folder))
        return folder
    }

    private static func week(withLeftovers: Bool = false) throws -> JSONValue {
        try ExchangeFixture.tools(folder: makeFolder(withLeftovers: withLeftovers))
            .call("week_details", arguments: ["block": "Autumn strength", "week": "W2"])
    }

    /// The rows of one of the tables, each as column → value.
    private static func rows(_ answer: JSONValue, _ key: String) -> [[String: JSONValue]] {
        guard case .array(let columns)? = answer[key]?["columns"],
              case .array(let rows)? = answer[key]?["rows"] else { return [] }
        let names = columns.compactMap(\.stringValue)
        return rows.compactMap { row -> [String: JSONValue]? in
            guard case .array(let cells) = row else { return nil }
            return Dictionary(uniqueKeysWithValues: zip(names, cells))
        }
    }

    // MARK: - week_details

    @Test("The leg day on the Sunday before and the next block's ride on the Monday after are listed")
    func sr_850df465_ak_f1r6_daysAroundTheWeek() throws {
        let answer = try Self.week()
        let around = Self.rows(answer, "around")
        let legDay = try #require(around.first { $0["date"] == "2026-11-08" })
        #expect(legDay["weekday"] == "Sun")
        #expect(legDay["block"] == "Autumn strength")
        #expect(legDay["week"] == "W1")
        #expect(legDay["kind"] == "strength")
        #expect(legDay["status"] == "completed")
        #expect(legDay["name"] == "Squat")
        #expect(legDay["rpe"]?.doubleValue == 8.5)
        #expect(legDay["minutes"]?.intValue == 60)
        #expect(legDay["load"]?.doubleValue == 95)
        #expect(legDay["legs"]?.intValue == 1)

        let ride = try #require(around.first { $0["date"] == "2026-11-16" })
        #expect(ride["block"] == "Winter bike")
        #expect(ride["week"] == "W1")
        #expect(ride["kind"] == "ride")
        #expect(ride["status"] == "planned")
        #expect(ride["name"] == "Endurance 60")
        #expect(ride["minutes"]?.intValue == 60)
        #expect(ride["load"] == .null)
        #expect(ride["legs"] == .null)

        // Only the two days on each side: the day before Saturday stays out, the week's own days too.
        #expect(!around.contains { $0["date"] == "2026-11-05" })
        #expect(!around.contains { $0["date"] == "2026-11-09" })
        #expect(answer["aroundHint"]?.stringValue?.contains("legs 1") == true)
    }

    @Test("An imported activity inside the week is listed with it, one on the Saturday before around it")
    func sr_850df465_ak_n5tm_importedActivities() throws {
        let answer = try Self.week()
        let inside = Self.rows(answer, "otherThisWeek")
        #expect(inside.count == 1)
        #expect(inside.first?["date"] == "2026-11-12")
        #expect(inside.first?["kind"] == "ride")
        #expect(inside.first?["status"] == "imported")
        #expect(inside.first?["name"] == "Pendeln")
        #expect(inside.first?["minutes"]?.intValue == 25)

        let around = Self.rows(answer, "around")
        let run = try #require(around.first { $0["date"] == "2026-11-07" })
        #expect(run["kind"] == "run")
        #expect(run["status"] == "imported")
        #expect(run["name"] == "Samstagslauf")
        #expect(run["minutes"]?.intValue == 45)
        // Sorted by date: Saturday's run before Sunday's leg day.
        #expect(around.map { $0["date"]?.stringValue } == ["2026-11-07", "2026-11-08", "2026-11-16"])
        #expect(!around.contains { $0["name"] == "Far away" })
    }

    @Test("A skipped and an overdue session of the week before are missed; a trained one is not")
    func sr_850df465_ak_c4m1_missedBefore() throws {
        let missed = Self.rows(try Self.week(), "missedBefore")
        #expect(missed.map { $0["date"]?.stringValue } == ["2026-11-03", "2026-11-04"])
        #expect(missed.map { $0["status"]?.stringValue } == ["skipped", "missed"])
        #expect(!missed.contains { $0["date"] == "2026-11-05" || $0["date"] == "2026-11-08" })
    }

    @Test("A started session and a day a closed block left behind are not missed")
    func sr_850df465_ak_w13s_startedAndDroppedNotMissed() throws {
        let answer = try Self.week(withLeftovers: true)
        let missed = Self.rows(answer, "missedBefore")
        #expect(missed.map { $0["date"]?.stringValue } == ["2026-11-03"])
        #expect(missed.first?["status"] == "skipped")
    }

    // MARK: - ride_history

    /// `RideHistoryToolTests`' rides with a leg day on 2026-10-07 (before the ride of 10-08) and
    /// the rides of 10-01 and 10-08 turned down by 5 %.
    private static func rideFolder() throws -> URL {
        let folder = try RideHistoryToolTests.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let scaling = #""scaling":{"overallPercent":-5,"sprintPercent":0,"anaerobicPercent":0,"mapPercent":0,"#
            + #""thresholdPercent":0},"#
        var text = try String(contentsOf: url, encoding: .utf8)
        for day in ["2026-10-01", "2026-10-08"] {
            text = text.replacingOccurrences(
                of: #""result":{"startedAt":"\#(day)T"#, with: #""result":{"# + scaling + #""startedAt":"\#(day)T"#
            )
        }
        let legDay = #"{"id":"DA200000-0000-4000-8000-000000000070","date":"2026-10-07T00:00:00.000+02:00","#
            + #""iteration":0,"type":"strength","status":"completed","startedAt":"2026-10-07T18:00:00.000+02:00","#
            + #""exercises":[{"exerciseId":"\#(ExchangeFixture.squatID)","status":"planned","#
            + #""plan":[[5,8,null,null,0]],"log":[[0,5,150,8,null,300,0]]}]},"#
        let marker = #"{"id":"DA200000-0000-4000-8000-000000000007""#
        #expect(text.contains(marker))
        text = text.replacingOccurrences(of: marker, with: legDay + marker)
        try Data(text.utf8).write(to: url)
        return folder
    }

    @Test("A ride the day after a leg day is marked legs, one without strength before it is not")
    func sr_22ffb4fd_ak_syn8_strengthBefore() throws {
        let answer = try RideHistoryToolTests.call(["ride": "custom-tempo"], folder: Self.rideFolder())
        #expect(RideHistoryToolTests.column(answer, "date") == ["2026-09-17", "2026-09-24", "2026-10-01", "2026-10-08"])
        #expect(RideHistoryToolTests.column(answer, "strengthBefore") == [.null, .null, .null, "legs"])
    }

    @Test("Each ride carries the mean power and heart rate of its first segment")
    func sr_22ffb4fd_ak_cbr5_opening() throws {
        let answer = try RideHistoryToolTests.call(["ride": "custom-tempo"], folder: Self.rideFolder())
        #expect(RideHistoryToolTests.column(answer, "openW") == [150, 150, 150, 150])
        #expect(RideHistoryToolTests.column(answer, "openHr") == [120, 120, 120, 120])
    }

    @Test("Two newest rides turned down in a row are counted, and the answer says how to read them")
    func sr_22ffb4fd_ak_xhh9_formDownInRow() throws {
        let folder = try Self.rideFolder()
        let answer = try RideHistoryToolTests.call(["ride": "custom-tempo", "limit": 3], folder: folder)
        #expect(RideHistoryToolTests.column(answer, "form%") == [.null, -5, -5])
        #expect(answer["formDownInRow"]?.intValue == 2)
        let hint = try #require(answer["hint"]?.stringValue)
        #expect(hint.contains("Twice in a row"))
        #expect(hint.contains("strengthBefore legs"))

        // Without a turned-down ride, nothing is counted.
        let plain = try RideHistoryToolTests.call(["ride": "custom-tempo"])
        #expect(plain["formDownInRow"] == nil)
    }

    // MARK: - training_load

    @Test("The training load's hint says that form measures load, not readiness")
    func sr_3aeba4db_ak_nbqf_formIsLoad() throws {
        let answer = try ExchangeFixture.tools(folder: Self.makeFolder()).call("training_load", arguments: [:])
        #expect(answer["hint"]?.stringValue?.contains("Form measures load, not readiness") == true)
    }
}
