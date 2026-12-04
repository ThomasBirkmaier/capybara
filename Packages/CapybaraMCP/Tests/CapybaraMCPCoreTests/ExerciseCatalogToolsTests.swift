import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Issue #862: `list_exercises` shows each exercise's muscles and finds exercises by muscle group
/// and by the words of their name, so Claude reuses the library instead of creating duplicates.
@Suite("Exercise catalog for Claude")
struct ExerciseCatalogToolsTests {

    private func queries() throws -> ExchangeQueries {
        let folder = try ExchangeFixture.makeFolder()
        return ExchangeQueries(
            data: try ExchangeFolder(url: folder).load(), calendar: ExchangeFixture.calendar, now: ExchangeFixture.now
        )
    }

    private static func names(_ result: JSONValue) -> [String] {
        ExchangeQueriesTests.objects(result["exercises"]).compactMap { $0["name"]?.stringValue }
    }

    @Test("Each exercise lists its muscles in whole percent, heaviest first; without shares none")
    func sr_1864cd95_ak_ns5v_musclesColumn() throws {
        let rows = ExchangeQueriesTests.objects(try queries().exercises(matching: nil, all: true)["exercises"])
        let muscles = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (String, String?)? in
            guard let name = row["name"]?.stringValue else { return nil }
            return (name, row["muscles"]?.stringValue)
        })
        #expect(muscles["Squat"] == "quads 40, glutes 30, lower_back_erectors 15, core 15")
        #expect(muscles["Lat Pulldown"] == "lats_upper_back 70, biceps 20, forearms 10")
        // The percents of a row add up to 100.
        let percents = (muscles["Paused Squat"] ?? nil)?.split(separator: ",").compactMap {
            Int($0.split(separator: " ").last ?? "")
        }
        #expect(percents?.reduce(0, +) == 100)

        let unassigned = ExchangeQueries(
            data: ExchangeData(context: try Self.contextWithoutShares(), history: nil),
            calendar: ExchangeFixture.calendar, now: ExchangeFixture.now
        )
        let bare = ExchangeQueriesTests.objects(unassigned.exercises(matching: "squat")["exercises"])
        #expect(bare.allSatisfy { $0["muscles"] == nil || $0["muscles"] == .null })
    }

    @Test("A muscle filter lists exercises with at least 15 % of it, most first, beyond the recent ones")
    func sr_1864cd95_ak_bmsz_muscleFilter() throws {
        let queries = try queries()
        let glutes = queries.exercises(matching: nil, muscle: "glutes")
        // Both squats train the glutes with 30 %: equal shares sort by name.
        #expect(Self.names(glutes) == ["Paused Squat", "Squat"])
        #expect(glutes["omitted"] == nil)
        // Paused Squat (50 %) before Squat (40 %).
        #expect(Self.names(queries.exercises(matching: nil, muscle: "quads")) == ["Paused Squat", "Squat"])
        // Forearms at 10 % don't count; biceps at 20 % do.
        #expect(Self.names(queries.exercises(matching: nil, muscle: "forearms")).isEmpty)
        #expect(Self.names(queries.exercises(matching: nil, muscle: "biceps")) == ["Lat Pulldown"])
        // Core at 15 % counts (the limit itself).
        #expect(Self.names(queries.exercises(matching: nil, muscle: "core")) == ["Squat"])
    }

    @Test("An unknown muscle group lists nothing and names the valid groups")
    func sr_1864cd95_ak_rtdn_unknownMuscle() throws {
        let result = try queries().exercises(matching: nil, muscle: "wings")
        #expect(result["count"]?.intValue == 0)
        let note = result["note"]?.stringValue ?? ""
        #expect(note.contains("wings") && note.contains("lats_upper_back") && note.contains("calves"))
    }

    @Test("A query's words find a name in any order")
    func sr_1864cd95_ak_tmbp_wordsInAnyOrder() throws {
        let queries = try queries()
        #expect(Self.names(queries.exercises(matching: "squat paused")) == ["Paused Squat"])
        #expect(Self.names(queries.exercises(matching: "pull lat")) == ["Lat Pulldown"])
        #expect(Self.names(queries.exercises(matching: "paus squ")) == ["Paused Squat"])
        #expect(Self.names(queries.exercises(matching: "front squat")).isEmpty)
    }

    /// The fixture's context with `muscleShares` empty.
    private static func contextWithoutShares() throws -> InterchangeCompactExport.Context {
        let folder = try ExchangeFixture.makeFolder()
        var context = try ExchangeFolder(url: folder).loadContext()
        context.muscleShares = [:]
        return context
    }
}
