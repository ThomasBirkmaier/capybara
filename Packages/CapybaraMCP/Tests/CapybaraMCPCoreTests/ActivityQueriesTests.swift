import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

@Suite("Imported activities (#592)")
struct ActivityQueriesTests {

    private func tools(withHistory: Bool = true) throws -> CapybaraTools {
        ExchangeFixture.tools(
            folder: try ExchangeFixture.makeFolder(withHistory: withHistory, withActivities: true)
        )
    }

    private func names(_ result: JSONValue) -> [String] {
        guard case .array(let activities)? = result["activities"] else { return [] }
        return activities.compactMap { $0["name"]?.stringValue }
    }

    @Test("The context's window wins; older activities come from the history, oldest first")
    func sr_a9d6ea7f_ak_k41f_mergesFiles() throws {
        let data = try ExchangeFolder(url: try ExchangeFixture.makeFolder(withActivities: true)).load()
        // "Gelöscht" lies inside the context's 8 weeks but isn't in the context any more.
        #expect(data.activities.map { $0.row.string("name") } == ["Alpenpass", "Lauf", "Sonntagsrunde"])
        #expect(data.activities.last?.note == "Mit Anna")
    }

    @Test("Range, sport filter and totals")
    func sr_a9d6ea7f_ak_k41f_listActivities() throws {
        let tools = try tools()
        let all = try tools.call("list_activities", arguments: ["from": "2026-08-01"])
        #expect(names(all) == ["Alpenpass", "Lauf", "Sonntagsrunde"])
        #expect(all["count"]?.intValue == 3)
        let first = all["totals"].flatMap { totals -> JSONValue? in
            if case .array(let rows) = totals { return rows.first }
            return nil
        }
        #expect(first?["sport"]?.stringValue == "ride")
        #expect(first?["count"]?.intValue == 2)
        #expect(first?["distanceKm"]?.intValue == 142)
        #expect(first?["movingHours"]?.doubleValue == 6)

        let recent = try tools.call("list_activities", arguments: [:])
        #expect(names(recent) == ["Lauf", "Sonntagsrunde"])
        guard case .array(let rows)? = recent["activities"], let ride = rows.last else {
            Issue.record("No activities")
            return
        }
        #expect(ride["date"]?.stringValue == "2026-11-01")
        #expect(ride["avgPower"]?.intValue == 185)
        #expect(ride["note"]?.stringValue == "Mit Anna")
        #expect(ride["id"]?.stringValue == "AC710000-0000-4000-8000-000000000003")

        let rides = try tools.call("list_activities", arguments: ["from": "2026-08-01", "sport": "cycling"])
        #expect(names(rides) == ["Alpenpass", "Sonntagsrunde"])
        let runs = try tools.call("list_activities", arguments: ["from": "2026-08-01", "sport": "run"])
        #expect(names(runs) == ["Lauf"])
        #expect(throws: ExchangeError.self) {
            try tools.call("list_activities", arguments: ["sport": "rowing"])
        }
    }

    @Test("Without a history only the context's weeks are there, and the answer says so")
    func sr_a9d6ea7f_ak_k41f_withoutHistory() throws {
        let result = try tools(withHistory: false).call("list_activities", arguments: ["from": "2026-08-01"])
        #expect(names(result) == ["Lauf", "Sonntagsrunde"])
        #expect(result["note"]?.stringValue?.contains("No history file") == true)
    }

    @Test("A folder without imported activities answers with none")
    func sr_a9d6ea7f_ak_k41f_noActivities() throws {
        let tools = ExchangeFixture.tools(folder: try ExchangeFixture.makeFolder())
        let result = try tools.call("list_activities", arguments: [:])
        #expect(result["count"]?.intValue == 0)
        #expect(names(result).isEmpty)
    }
}
