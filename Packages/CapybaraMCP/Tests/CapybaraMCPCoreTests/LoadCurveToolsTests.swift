import CapybaraMCPCore
import CapybaraTraining
import Foundation
import Testing

@Suite("Load curves (#734)")
struct LoadCurveToolsTests {
    private static let squat = ExchangeFixture.squatID

    /// The fixture folder with `records` (JSON objects) as the profile's load curves.
    private func makeFolder(curves records: String?) throws -> URL {
        let folder = try ExchangeFixture.makeFolder()
        guard let records else { return folder }
        let url = ExchangeFixture.contextFile(in: folder)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let range = try #require(text.range(of: #""profile":{"#))
        try Data(text.replacingCharacters(in: range, with: #""profile":{"loadCurves":[\#(records)],"#).utf8)
            .write(to: url)
        return folder
    }

    private static func record(slope: Double, days: Int, personal: Bool) -> String {
        #"{"exerciseId":"\#(squat)","slope":\#(slope),"deviation":0.021,"measuredDays":\#(days),"#
            + #""personal":\#(personal)}"#
    }

    private func bestSquatEstimate(in folder: URL) throws -> Double? {
        let data = try ExchangeFolder(url: folder).load()
        let queries = ExchangeQueries(data: data, calendar: ExchangeFixture.calendar, now: ExchangeFixture.now)
        let squat = try queries.resolveExercise("Squat")
        let range = try queries.range(from: "2026-11-01", to: "2026-11-08", defaultDays: 7)
        return queries.exerciseHistory(squat, in: range)["bestE1rmKg"]?.doubleValue
    }

    /// The best of the fixture's two squat sets on 2 November (5 × 140 @ 7.5, 7 × 140 @ 9).
    private static func expectedBest(_ curve: LoadCurve) throws -> Double {
        let first = try #require(OneRepMax.estimated(weight: 140, reps: 5, rpe: 7.5, curve: curve))
        let second = try #require(OneRepMax.estimated(weight: 140, reps: 7, rpe: 9, curve: curve))
        return (max(first, second) * 10).rounded() / 10
    }

    @Test("profile lists each lift's curve with what it means against the chart")
    func sr_65393363_ak_rvpv_profileTable() throws {
        let folder = try makeFolder(curves: Self.record(slope: -0.1, days: 31, personal: true))
        let profile = try ExchangeFixture.tools(folder: folder).call("profile", arguments: [:])
        let row = ExchangeQueriesTests.objects(profile["loadCurves"]).first
        #expect(row?["exercise"]?.stringValue == "Squat")
        #expect(row?["personal"] == .bool(true))
        #expect(row?["measuredDays"]?.intValue == 31)
        #expect(row?["slope"]?.doubleValue == -0.1)
        #expect(row?["slopeDeviation"]?.doubleValue == 0.021)
        // exp(−0.1 × 0.9) − 1 = −8.6 %: ten reps to failure go with 8.6 % less than the chart says.
        #expect(row?["tenRepsToFailureVsChartPercent"]?.doubleValue == -8.6)

        // An export from before has no curves.
        let plain = try ExchangeFixture.tools(folder: try self.makeFolder(curves: nil)).call("profile", arguments: [:])
        #expect(plain["loadCurves"] == nil)
    }

    @Test("A personal curve reads the e1RM of the lift's sets; one still learning reads the chart")
    func sr_65393363_ak_rvpv_estimates() throws {
        let personal = try makeFolder(curves: Self.record(slope: -0.1, days: 31, personal: true))
        let withCurve = try Self.expectedBest(LoadCurve(slope: -0.1))
        #expect(try bestSquatEstimate(in: personal) == withCurve)
        #expect(withCurve > (try Self.expectedBest(.standard)))

        let learning = try makeFolder(curves: Self.record(slope: -0.1, days: 12, personal: false))
        #expect(try bestSquatEstimate(in: learning) == (try Self.expectedBest(.standard)))
        #expect(try bestSquatEstimate(in: try makeFolder(curves: nil)) == (try Self.expectedBest(.standard)))
    }

    @Test("A variation reads its base lift's curve, an accessory the chart")
    func sr_65393363_ak_rvpv_curveOfExercise() throws {
        let data = try ExchangeFolder(url: try makeFolder(curves: Self.record(slope: -0.1, days: 31, personal: true)))
            .load()
        // The fixture's export is of old rules (version 2): its weights knew no fatigue per set.
        #expect(!data.knowsSetFatigue)
        let bent = LoadCurve(slope: -0.1, fatigue: 0)
        let chart = LoadCurve(slope: 0, fatigue: 0)
        #expect(data.curve(forExercise: UUID(uuidString: ExchangeFixture.squatID)) == bent)
        #expect(data.curve(forExercise: UUID(uuidString: ExchangeFixture.pausedSquatID)) == bent)
        #expect(data.curve(forExercise: UUID(uuidString: ExchangeFixture.latPulldownID)) == chart)
        #expect(data.curve(forExercise: nil) == chart)
    }

    @Test("An export of current rules reads each lift's fatigue per set, the general one without a record")
    func sr_f69bf59d_ak_rg03_fatigueOfExercise() throws {
        let folder = try makeFolder(curves: #"{"exerciseId":"\#(Self.squat)","slope":-0.1,"deviation":0.021,"#
            + #""measuredDays":31,"personal":true,"fatigue":0.031,"fatigueDeviation":0.004}"#)
        let url = ExchangeFixture.contextFile(in: folder)
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let current = #""rulesVersion":\#(InterchangeWeeklySeries.currentRulesVersion),"#
        try Data(text.replacingOccurrences(of: #""rulesVersion":2,"#, with: current).utf8).write(to: url)
        let data = try ExchangeFolder(url: folder).load()
        #expect(data.knowsSetFatigue)
        #expect(data.curve(forExercise: UUID(uuidString: ExchangeFixture.squatID)) == LoadCurve(slope: -0.1, fatigue: 0.031))
        #expect(data.curve(forExercise: UUID(uuidString: ExchangeFixture.latPulldownID)) == .standard)

        let profile = try ExchangeFixture.tools(folder: folder).call("profile", arguments: [:])
        #expect(ExchangeQueriesTests.objects(profile["loadCurves"]).first?["fatiguePerSetPercent"]?.doubleValue == 3.1)
    }
}
