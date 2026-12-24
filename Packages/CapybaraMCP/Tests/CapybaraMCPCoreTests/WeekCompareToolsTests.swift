import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

/// Testing round 2 of #1117: a week read against the weeks before it.
@Suite("Week against the weeks before")
struct WeekCompareToolsTests {
    private typealias Cell = InterchangeTrainingLoad.Cell

    private static func loadWeek(_ monday: String, total: Int) -> [Cell] {
        [.string(monday + "T00:00:00.000+01:00"), .int(total), .int(0), .int(total), .int(1), .int(0),
         .int(0), .int(40), .int(45), .int(-5)]
    }

    private static func folder() throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
        let load = InterchangeTrainingLoad(
            weeks: [
                loadWeek("2026-10-05", total: 100), loadWeek("2026-10-12", total: 150),
                loadWeek("2026-10-19", total: 250), loadWeek("2026-10-26", total: 300),
                loadWeek("2026-11-02", total: 400)
            ],
            blocks: nil, sessions: []
        )
        let json = String(decoding: try JSONEncoder().encode(load), as: UTF8.self)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            .replacingOccurrences(of: #""blocks":["#, with: #""trainingLoad":"# + json + #","blocks":["#)
        try Data(text.utf8).write(to: url)
        return folder
    }

    @Test("Week details read the week's load, systemic load and hardest sets against the weeks before")
    func sr_65393363_ak_njtw_againstPreviousWeeks() throws {
        let tools = ExchangeFixture.tools(folder: try Self.folder())
        let week = try tools.call("week_details", arguments: ["block": "Autumn strength", "week": "W1"])
        let compare = try #require(week["againstPreviousWeeks"], "\(week)")
        #expect(compare["load"]?.doubleValue == 400)
        // The four calendar weeks before: 100, 150, 250, 300.
        #expect(compare["loadMeanBefore"]?.doubleValue == 200)
        #expect(compare["loadPercentOfMean"]?.intValue == 200)
        #expect((compare["systemicLoad"]?.doubleValue ?? 0) > 0)
        #expect((compare["plannedSystemicLoad"]?.doubleValue ?? 0) > 0)
        // The squat's second set was planned and lifted at RPE 9.
        #expect(compare["setsAtRpe9Plus"]?.intValue == 1)
        #expect(compare["plannedSetsAtRpe9Plus"]?.intValue == 1)
        #expect(compare["hint"] != nil)
    }
}
