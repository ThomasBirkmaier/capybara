import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

@Suite("Training load (#594)")
struct TrainingLoadQueriesTests {
    private typealias Cell = InterchangeTrainingLoad.Cell

    private static let recentSession: [Cell] = [
        .string("2026-11-02T18:00:00.000+01:00"), .string("DA100001-0000-4000-8000-000000000001"),
        .string("strength"), .int(0), .int(60), .int(80), .string("sessionRPE"), .double(120.5)
    ]
    private static let oldRide: [Cell] = [
        .string("2026-08-02T10:00:00.000+02:00"), .string("AC710000-0000-4000-8000-000000000001"),
        .string("ride"), .int(1), .int(60), .int(100), .string("power"), .null
    ]

    private static var contextLoad: InterchangeTrainingLoad {
        InterchangeTrainingLoad(
            weeks: [
                [
                    .string("2026-10-26T00:00:00.000+01:00"), .int(90), .int(100), .int(190), .int(1), .int(2),
                    .int(120), .int(40), .int(50), .int(-10)
                ],
                [
                    .string("2026-11-02T00:00:00.000+01:00"), .int(80), .int(0), .int(80), .int(1), .int(0),
                    .int(0), .int(42), .int(45), .int(-3)
                ]
            ],
            blocks: [[
                .string(ExchangeFixture.autumnBlockID), .string("Autumn strength"),
                .string("2026-11-02T00:00:00.000+01:00"), .string("2026-11-05T12:00:00.000+01:00"), .int(1),
                .int(0), .int(0), .int(80), .null, .null
            ]],
            sessions: [recentSession]
        )
    }

    /// The fixture folder with `trainingLoad` in the context (and the old ride in the history).
    private func tools(withLoad: Bool = true) throws -> CapybaraTools {
        let folder = try ExchangeFixture.makeFolder()
        guard withLoad else { return ExchangeFixture.tools(folder: folder) }
        try insert(contextLoad: Self.contextLoad, into: ExchangeFixture.contextFile(in: folder))
        try insert(
            contextLoad: InterchangeTrainingLoad(weeks: nil, blocks: nil, sessions: [Self.oldRide, Self.recentSession]),
            into: ExchangeFixture.historyFile(in: folder)
        )
        return ExchangeFixture.tools(folder: folder)
    }

    private func insert(contextLoad load: InterchangeTrainingLoad, into url: URL) throws {
        let json = String(decoding: try JSONEncoder().encode(load), as: UTF8.self)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        guard let range = text.range(of: #""blocks":["#) else {
            Issue.record("No blocks in \(url.lastPathComponent)")
            return
        }
        try Data(text.replacingCharacters(in: range, with: #""trainingLoad":"# + json + #","blocks":["#).utf8)
            .write(to: url)
    }

    @Test("Weeks in the range with totals, the blocks, and sessions only on request")
    func sr_e9f21fae_ak_f877_weeksAndTotals() throws {
        let result = try tools().call("training_load", arguments: ["from": "2026-10-01"])
        let weeks = ExchangeQueriesTests.objects(result["weeks"])
        #expect(weeks.count == 2)
        #expect(weeks.first?["week"]?.stringValue == "2026-10-26")
        #expect(weeks.last?["form"]?.intValue == -3)
        #expect(result["totals"]?["total"]?.intValue == 270)
        #expect(result["totals"]?["rideHours"]?.doubleValue == 2)
        #expect(result["rules"]?["fitnessDays"]?.intValue == 42)
        let blocks = ExchangeQueriesTests.objects(result["blocks"])
        #expect(blocks.first?["name"]?.stringValue == "Autumn strength")
        #expect(blocks.first?["start"]?.stringValue == "2026-11-02")
        #expect(result["sessions"] == nil)

        let lastWeek = try tools().call("training_load", arguments: ["from": "2026-11-01"])
        #expect(ExchangeQueriesTests.objects(lastWeek["weeks"]).count == 1)
        #expect(lastWeek["earlierWeeks"]?.intValue == 1)
        #expect(lastWeek["more"] != nil)
    }

    @Test("Issue #649: without a range the last 16 weeks; blocks outside the range are only counted")
    func sr_e9f21fae_ak_f877_defaultRange() throws {
        let result = try tools().call("training_load", arguments: [:])
        #expect(result["from"]?.stringValue == "2026-07-16")
        #expect(ExchangeQueriesTests.objects(result["weeks"]).count == 2)
        let later = try tools().call("training_load", arguments: ["from": "2026-11-06", "to": "2026-11-30"])
        #expect(later["blocks"] == nil)
        #expect(later["otherBlocks"]?.intValue == 1)
    }

    @Test("Sessions: the history's before the context's window, the context's within it")
    func sr_e9f21fae_ak_f877_sessions() throws {
        let result = try tools().call("training_load", arguments: ["from": "2026-07-01", "includeSessions": true])
        let sessions = ExchangeQueriesTests.objects(result["sessions"])
        #expect(sessions.count == 2)
        #expect(sessions.first?["kind"]?.stringValue == "ride")
        #expect(sessions.first?["imported"]?.intValue == 1)
        #expect(sessions.last?["date"]?.stringValue == "2026-11-02")
        #expect(sessions.last?["imported"]?.intValue == 0)
        #expect(sessions.last?["strain"]?.doubleValue == 120.5)
    }

    @Test("An export without the load says so")
    func sr_e9f21fae_ak_f877_missing() throws {
        let result = try tools(withLoad: false).call("training_load", arguments: [:])
        #expect(result["note"]?.stringValue?.contains("Export now") == true)
    }
}
