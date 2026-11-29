import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

@Suite("Learned factors (#735)")
struct LearnedFactorToolsTests {

    /// The fixture folder with Paused Squat (factor 0.85 on Squat) logged once in W1 and, unless
    /// `learned` is false, its learned factor in the profile.
    private func makeFolder(learned: Bool) throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        let url = ExchangeFixture.contextFile(in: folder)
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
        if learned {
            var profile = try #require(root["profile"] as? [String: Any])
            profile["learnedFactors"] = [[
                "exerciseId": ExchangeFixture.pausedSquatID, "baseExerciseId": ExchangeFixture.squatID,
                "entered": 0.85, "factor": 0.912, "deviation": 0.018, "measuredDays": 9, "proposed": 0.91
            ] as [String: Any]]
            root["profile"] = profile
        }
        try JSONSerialization.data(withJSONObject: root).write(to: url)
        return folder
    }

    private func queries(learned: Bool) throws -> ExchangeQueries {
        let data = try ExchangeFolder(url: try makeFolder(learned: learned)).load()
        return ExchangeQueries(data: data, calendar: ExchangeFixture.calendar, now: ExchangeFixture.now)
    }

    @Test("list_exercises shows a variation's learned and proposed factor")
    func sr_65393363_ak_rvpv_listExercises() throws {
        let rows = ExchangeQueriesTests.objects(try queries(learned: true).exercises(matching: "squat")["exercises"])
        let paused = try #require(rows.first { $0["name"]?.stringValue == "Paused Squat" })
        #expect(paused["oneRepMaxFactor"]?.doubleValue == 0.85)
        #expect(paused["learnedFactor"]?.doubleValue == 0.91)
        #expect(paused["proposedFactor"]?.doubleValue == 0.91)
        let squat = try #require(rows.first { $0["name"]?.stringValue == "Squat" })
        #expect(squat["learnedFactor"] == .null)

        // An export from before has none.
        let plain = ExchangeQueriesTests.objects(try queries(learned: false).exercises(matching: "squat")["exercises"])
        #expect(plain.first { $0["name"]?.stringValue == "Paused Squat" }?["learnedFactor"] == .null)
    }

    @Test("block_review shows the learned factor next to the observed one")
    func sr_65393363_ak_rvpv_blockReview() throws {
        let queries = try queries(learned: true)
        let review = queries.blockReview(try queries.resolveBlock(nil))
        guard case .array(let exercises)? = review["exercises"] else {
            Issue.record("no exercises")
            return
        }
        let paused = try #require(exercises.first { $0["name"]?.stringValue == "Paused Squat" })
        #expect(paused["variation"]?["observedFactor"] != nil)
        #expect(paused["variation"]?["learnedFactor"]?.doubleValue == 0.91)
        #expect(paused["variation"]?["learnedFactorDays"]?.intValue == 9)
        #expect(paused["variation"]?["proposedFactor"]?.doubleValue == 0.91)

        let plain = try self.queries(learned: false)
        guard case .array(let older)? = plain.blockReview(try plain.resolveBlock(nil))["exercises"] else {
            Issue.record("no exercises")
            return
        }
        let olderPaused = try #require(older.first { $0["name"]?.stringValue == "Paused Squat" })
        #expect(olderPaused["variation"]?["learnedFactor"] == nil)
    }
}
