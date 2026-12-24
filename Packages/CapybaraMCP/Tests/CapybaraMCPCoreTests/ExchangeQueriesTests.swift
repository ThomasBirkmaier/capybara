import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

@Suite("Exchange queries (#524)")
struct ExchangeQueriesTests {

    private func load(withHistory: Bool = true) throws -> ExchangeData {
        let folder = try ExchangeFixture.makeFolder(withHistory: withHistory)
        return try ExchangeFolder(url: folder).load()
    }

    private func queries(withHistory: Bool = true) throws -> ExchangeQueries {
        ExchangeQueries(
            data: try load(withHistory: withHistory), calendar: ExchangeFixture.calendar, now: ExchangeFixture.now
        )
    }

    @Test("The context's version of a block wins over the history's, blocks oldest first")
    func sr_65393363_ak_ggfx_mergesBlocks() throws {
        let data = try load()
        #expect(data.blocks.map(\.name) == ["Summer strength", "Autumn strength"])
        #expect(data.blocks.last?.status == .active)
        #expect(data.historyLagsBehind)
        #expect(data.exercises.count == 3)
        #expect(data.oneRepMaxes[UUID(uuidString: ExchangeFixture.squatID) ?? UUID()]?.kg == 182.5)
    }

    @Test("Without a history file only the context's blocks are there")
    func sr_65393363_ak_ggfx_withoutHistory() throws {
        let data = try load(withHistory: false)
        #expect(data.history == nil)
        #expect(data.blocks.map(\.name) == ["Autumn strength"])
    }

    @Test("A missing folder or context file explains what to do")
    func sr_65393363_ak_ggfx_missingFiles() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: "no-such-\(UUID().uuidString)")
        #expect(throws: ExchangeError.self) { try ExchangeFolder(url: missing).loadContext() }
        let empty = FileManager.default.temporaryDirectory.appending(path: "empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        do {
            _ = try ExchangeFolder(url: empty).loadContext()
            Issue.record("expected an error")
        } catch {
            #expect(error.message.contains("Settings › Claude exchange"))
        }
    }

    /// Issue #649: a table's rows as objects by its column names.
    static func objects(_ table: JSONValue?) -> [[String: JSONValue]] {
        guard case .array(let columns)? = table?["columns"], case .array(let rows)? = table?["rows"] else { return [] }
        let names = columns.compactMap(\.stringValue)
        return rows.map { row in
            guard case .array(let cells) = row else { return [:] }
            return Dictionary(uniqueKeysWithValues: zip(names, cells))
        }
    }

    @Test("Exercises filter by name and carry the current 1RM, as a table")
    func sr_65393363_ak_qb4n_listExercises() throws {
        let result = try queries().exercises(matching: "squat")
        #expect(result["count"]?.intValue == 2)
        let rows = Self.objects(result["exercises"])
        #expect(rows.compactMap { $0["name"]?.stringValue } == ["Paused Squat", "Squat"])
        #expect(rows.first?["baseExercise"]?.stringValue == "Squat")
        #expect(rows.last?["oneRepMaxKg"]?.doubleValue == 182.5)
        #expect(result["omitted"] == nil)
    }

    @Test("Issue #649: without a filter only main lifts and the recent blocks' exercises")
    func sr_65393363_ak_qb4n_listExercisesDefault() throws {
        let queries = try queries()
        let recent = Self.objects(queries.exercises(matching: nil)["exercises"])
        let all = Self.objects(queries.exercises(matching: nil, all: true)["exercises"])
        #expect(all.count == 3)
        #expect(recent.contains { $0["name"]?.stringValue == "Squat" })
        #expect(recent.count <= all.count)
        let kinds = Self.objects(queries.exercises(matching: nil, kind: "main_lift")["exercises"])
        #expect(kinds.compactMap { $0["name"]?.stringValue } == ["Squat"])
    }

    @Test("An exercise resolves by id, exact name or a unique part; several matches are named")
    func sr_65393363_ak_qb4n_resolveExercise() throws {
        let queries = try queries()
        #expect(try queries.resolveExercise(ExchangeFixture.latPulldownID).name == "Lat Pulldown")
        #expect(try queries.resolveExercise("squat").name == "Squat")
        #expect(try queries.resolveExercise("pulldown").name == "Lat Pulldown")
        do {
            _ = try queries.resolveExercise("Sq")
            Issue.record("expected an error")
        } catch {
            #expect(error.message.contains("Paused Squat") && error.message.contains("Squat"))
        }
    }

    @Test("Exercise history reaches into the history file and computes the app's e1RM per set")
    func sr_65393363_ak_rqhv_exerciseHistory() throws {
        let queries = try queries()
        let squat = try queries.resolveExercise("Squat")
        let range = try queries.range(from: "2026-09-01", to: "2026-11-30", defaultDays: 42)
        let result = queries.exerciseHistory(squat, in: range)
        guard case .array(let days)? = result["days"] else {
            Issue.record("no days")
            return
        }
        #expect(days.compactMap { $0["date"]?.stringValue } == ["2026-09-07", "2026-11-02", "2026-11-09"])
        #expect(days[1]["block"]?.stringValue == "Autumn strength")
        #expect(days[2]["deloadWeek"]?.boolValue == true)
        #expect(days[2]["logged"] == nil)
        let expected = try #require(OneRepMax.estimated(weight: 140, reps: 7, rpe: 9))
        #expect(days[1]["bestE1rmKg"]?.doubleValue == (expected * 10).rounded() / 10)
        #expect(result["bestE1rmKg"]?.doubleValue == (expected * 10).rounded() / 10)
    }

    @Test("Sets outside the reliable range get no e1RM")
    func sr_65393363_ak_rqhv_unreliableSets() throws {
        let queries = try queries()
        let pulldown = try queries.resolveExercise("Lat Pulldown")
        let range = try queries.range(from: "2026-11-01", to: "2026-11-08", defaultDays: 7)
        let result = queries.exerciseHistory(pulldown, in: range)
        guard case .array(let days)? = result["days"], case .array(let sets)? = days.first?["logged"] else {
            Issue.record("no sets")
            return
        }
        #expect(sets.count == 2)
        #expect(sets[0]["e1rmKg"] == nil)        // 10 reps
        #expect(sets[1]["skipped"]?.boolValue == true)
        #expect(days.first?["bestE1rmKg"] == nil)
        #expect(days.first?["tonnageKg"]?.doubleValue == 600)
    }

    @Test("A date range rejects a bad date and a reversed range")
    func sr_65393363_ak_rqhv_ranges() throws {
        let queries = try queries()
        #expect(throws: ExchangeError.self) { try queries.range(from: "07.09.2026", to: nil, defaultDays: 7) }
        #expect(throws: ExchangeError.self) { try queries.range(from: "2026-11-02", to: "2026-11-01", defaultDays: 7) }
    }

    @Test("Weekly series rows carry block and week names and filter by range")
    func sr_65393363_ak_b3j4_weeklySeries() throws {
        let queries = try queries()
        let squat = try queries.resolveExercise("Squat")
        let range = try queries.range(from: "2026-10-01", to: "2026-12-31", defaultDays: 0)
        let result = queries.weeklySeries(exercise: squat, in: range, includeRides: true)
        let rows = Self.objects(.object([
            "columns": result["liftColumns"] ?? .null, "rows": result["lifts"]?["Squat"] ?? .null
        ]))
        #expect(rows.count == 1)
        #expect(rows.first?["weekStart"]?.stringValue == "2026-11-02")
        #expect(rows.first?["block"]?.stringValue == "Autumn strength")
        #expect(rows.first?["week"]?.stringValue == "W1")
        #expect(rows.first?["e1rmKg"]?.doubleValue == 180.1)
        #expect(rows.first?["blockId"] == nil)
        #expect(result["rides"] == nil)
        // Issue #649: the September week lies before the range and is counted, not listed.
        #expect(result["earlierWeekRows"]?.intValue == 1)
    }

    @Test("Issue #649: the history's older weekly rows join the context's, the context's row wins")
    func sr_65393363_ak_b3j4_weeklySeriesFromBothFiles() throws {
        let folder = try ExchangeFixture.makeFolder()
        let historyURL = ExchangeFixture.historyFile(in: folder)
        let history = String(decoding: try Data(contentsOf: historyURL), as: UTF8.self)
        let series = #"""
            "weeklySeries":{"rulesVersion":2,
             "columns":{"lifts":["weekStart","blockId","cycleId","deload","e1rmKg","hardSets","plannedHardSets","firstSetRpe","plannedRpe"],
              "rides":["weekStart","blockId","cycleId","deload","rides","minutes","kilojoules","avgPower"]},
             "lifts":{"C0FFEE00-0000-4000-8000-000000000001":[
              ["2026-08-31T00:00:00.000+02:00","B10C0000-0000-4000-8000-000000000001","C1C10000-0000-4000-8000-000000000009",0,150,2,2,8,8],
              ["2026-09-07T00:00:00.000+02:00","B10C0000-0000-4000-8000-000000000001","C1C10000-0000-4000-8000-000000000001",0,1,2,2,8,8]]},
             "rides":[]},
            """#
        try Data(history.replacingOccurrences(of: #""blocks":["#, with: series + #""blocks":["#).utf8).write(to: historyURL)
        let data = try ExchangeFolder(url: folder).load()
        let rows = data.weeklySeries?.lifts[ExchangeFixture.squatID] ?? []
        #expect(rows.count == 3)
        #expect(rows.first?[4] == .int(150))
        // The September week is in both files: the context's 155.2 wins over the history's 1.
        #expect(rows[1][4] == .double(155.2))
    }

    @Test("Block review defaults to the running block and tallies plan against done")
    func sr_65393363_ak_b3j4_blockReview() throws {
        let queries = try queries()
        let block = try queries.resolveBlock(nil)
        #expect(block.name == "Autumn strength")
        #expect(try queries.resolveBlock("summer").name == "Summer strength")
        let review = queries.blockReview(block)
        guard case .array(let weeks)? = review["weeks"], case .array(let exercises)? = review["exercises"] else {
            Issue.record("no review")
            return
        }
        #expect(weeks.count == 2)
        #expect(weeks[0]["plannedSets"]?.intValue == 4)
        #expect(weeks[0]["performedSets"]?.intValue == 3)
        #expect(weeks[1]["deload"]?.boolValue == true)
        let squat = try #require(exercises.first { $0["name"]?.stringValue == "Squat" })
        #expect(squat["plannedSets"]?.intValue == 4)
        #expect(squat["performedSets"]?.intValue == 2)
        let pulldown = try #require(exercises.first { $0["name"]?.stringValue == "Lat Pulldown" })
        #expect(pulldown["skippedSets"]?.intValue == 1)
        #expect(review["plannedOneRepMaxesKg"]?["Squat"]?.doubleValue == 175)
        #expect(review["strengthSessions"]?["averageMinutes"]?.doubleValue == 62)
    }

    @Test("A running block's review counts what was due by today apart from what lies ahead")
    func sr_65393363_ak_sgj5_blockSoFar() throws {
        let queries = try queries()
        let review = queries.blockReview(try queries.resolveBlock(nil))
        let soFar = try #require(review["soFar"])
        #expect(soFar["dueSessions"]?.intValue == 1)
        #expect(soFar["done"]?.intValue == 1)
        #expect(soFar["plannedSetsDue"]?.intValue == 4)
        #expect(soFar["performedSets"]?.intValue == 3)
        #expect(soFar["setsDonePercent"]?.intValue == 75)
        #expect(soFar["sessionsAhead"]?.intValue == 1)
        #expect(soFar["plannedSetsAhead"]?.intValue == 2)
        guard case .array(let exercises)? = review["exercises"] else {
            Issue.record("no exercises")
            return
        }
        let squat = try #require(exercises.first { $0["name"]?.stringValue == "Squat" })
        #expect(squat["plannedSetsDue"]?.intValue == 2)
        // A closed block has nothing ahead.
        #expect(queries.blockReview(try queries.resolveBlock("summer"))["soFar"] == nil)
    }

    @Test("Issue #603: block review shows a variation's factor next to the one its sets imply")
    func sr_65393363_ak_b3j4_variationFactor() throws {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        // Paused Squat (factor 0.85 on Squat) logged once in W1: 5 × 140 kg at RPE 8.
        var root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var blocks = try #require(root["blocks"] as? [[String: Any]])
        var cycles = try #require(blocks[0]["cycles"] as? [[String: Any]])
        var days = try #require(cycles[0]["days"] as? [[String: Any]])
        var slots = try #require(days[0]["exercises"] as? [[String: Any]])
        slots.append([
            "exerciseId": ExchangeFixture.pausedSquatID, "status": "planned",
            "plan": [[5, 8, NSNull(), NSNull(), 0] as [Any]], "log": [[0, 5, 140, 8, NSNull(), 1000, 0] as [Any]]
        ])
        days[0]["exercises"] = slots
        cycles[0]["days"] = days
        blocks[0]["cycles"] = cycles
        root["blocks"] = blocks
        try JSONSerialization.data(withJSONObject: root).write(to: url)

        let data = try ExchangeFolder(url: folder).load()
        let queries = ExchangeQueries(data: data, calendar: ExchangeFixture.calendar, now: ExchangeFixture.now)
        let review = queries.blockReview(try queries.resolveBlock(nil))
        guard case .array(let exercises)? = review["exercises"] else {
            Issue.record("no exercises")
            return
        }
        let paused = try #require(exercises.first { $0["name"]?.stringValue == "Paused Squat" })
        let estimate = (try #require(OneRepMax.estimated(weight: 140, reps: 5, rpe: 8)) * 10).rounded() / 10
        #expect(paused["reliableSets"]?.intValue == 1)
        #expect(paused["variation"]?["baseExercise"]?.stringValue == "Squat")
        #expect(paused["variation"]?["baseOneRepMaxKg"]?.doubleValue == 175)
        #expect(paused["variation"]?["oneRepMaxFactor"]?.doubleValue == 0.85)
        #expect(paused["variation"]?["observedFactor"]?.doubleValue == (estimate / 175 * 100).rounded() / 100)
        let squat = try #require(exercises.first { $0["name"]?.stringValue == "Squat" })
        #expect(squat["variation"] == nil)
    }

    @Test("The free-rides container is no training block (#524)")
    func sr_65393363_ak_ggfx_freeRidesContainer() throws {
        let data = try ExchangeFolder(url: try ExchangeFixture.makeFolder(withFreeRides: true)).load()
        #expect(data.blocks.count == 3)
        #expect(data.trainingBlocks.map(\.name) == ["Summer strength", "Autumn strength"])
        #expect(data.weekPlanState.blocks.map(\.name) == ["Autumn strength"])
        let queries = ExchangeQueries(data: data, calendar: ExchangeFixture.calendar, now: ExchangeFixture.now)
        #expect(try queries.resolveBlock(nil).name == "Autumn strength")
        guard case .array(let blocks)? = queries.blocks()["blocks"] else {
            Issue.record("no blocks")
            return
        }
        #expect(blocks.count == 2)
    }

    @Test("A block name resolves exactly first; an ambiguous part is an error")
    func sr_65393363_ak_qb4n_resolveBlockNames() throws {
        let queries = try queries()
        #expect(try queries.resolveBlock("autumn strength").name == "Autumn strength")
        #expect(throws: ExchangeError.self) { try queries.resolveBlock("strength") }
        #expect(throws: ExchangeError.self) { try queries.resolveBlock("Winter") }
    }

    @Test("Impossible calendar dates are rejected, not rolled over")
    func sr_65393363_ak_rqhv_impossibleDates() throws {
        let queries = try queries()
        #expect(throws: ExchangeError.self) { try queries.range(from: "2026-02-30", to: nil, defaultDays: 7) }
        #expect(throws: ExchangeError.self) { try queries.range(from: nil, to: "2026-13-01", defaultDays: 7) }
    }

    @Test("Without a range the history covers the last six weeks up to today")
    func sr_65393363_ak_rqhv_defaultRange() throws {
        let queries = try queries()
        let range = try queries.range(from: nil, to: nil, defaultDays: 42)
        #expect(ExchangeDates.day(range.upperBound, calendar: ExchangeFixture.calendar) == "2026-11-05")
        #expect(ExchangeDates.day(range.lowerBound, calendar: ExchangeFixture.calendar) == "2026-09-24")
    }

    @Test("List blocks counts the days")
    func sr_65393363_ak_ggfx_listBlocks() throws {
        let result = try queries().blocks()
        guard case .array(let blocks)? = result["blocks"] else {
            Issue.record("no blocks")
            return
        }
        #expect(blocks.count == 2)
        #expect(blocks[1]["days"]?["strength"]?["completed"]?.intValue == 1)
        #expect(blocks[1]["days"]?["strength"]?["open"]?.intValue == 1)
        #expect(blocks[1]["endDate"]?.stringValue == "2026-11-09")
    }
}
