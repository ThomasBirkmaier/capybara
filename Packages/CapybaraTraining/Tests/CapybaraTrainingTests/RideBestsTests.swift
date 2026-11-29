import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #469: best efforts from the recording and the profile suggestions they make.
@Suite("RideBests")
@MainActor
struct RideBestsTests {

    private let rideStart = Date(timeIntervalSince1970: 1_795_341_600)

    private static func value(_ value: Double) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: .pedals)
    }

    /// `power[n]` W and `heartRate[n]` bpm per second.
    private static func recording(power: [Int?], heartRate: [Int?] = []) -> RideSamples {
        var samples = RideSamples()
        for second in 0..<max(power.count, heartRate.count) {
            let watts = second < power.count ? power[second] : nil
            let bpm = second < heartRate.count ? heartRate[second] : nil
            samples.record(
                second: second, power: watts.map { value(Double($0)) }, cadence: nil,
                heartRate: bpm.map { value(Double($0)) }
            )
        }
        return samples
    }

    /// 25 min: 10 min at 200 W, 5 min at 320 W with a 60-s 400 W block and a 5-s 900 W sprint
    /// inside, then 10 min at 200 W.
    private static func ride() -> RideSamples {
        var power = Array(repeating: 200, count: 600)
        var block = Array(repeating: 320, count: 300)
        for second in 100..<160 { block[second] = 400 }
        for second in 200..<205 { block[second] = 900 }
        power += block
        power += Array(repeating: 200, count: 600)
        return recording(power: power.map { $0 })
    }

    @Test("Bests: rolling means over 5 s, 1 min, 5 min and 20 min")
    func sr_39fe776e_ak_cc3v_bests() {
        let bests = RideBests.bests(Self.ride())
        #expect(bests.fiveSeconds == 900)
        #expect(bests.oneMinute == 400)
        // The 5-min block: 235 s × 320 + 60 s × 400 + 5 s × 900, over 300 s.
        let blockJoules: Double = 235 * 320 + 60 * 400 + 5 * 900
        #expect(bests.fiveMinutes == Int((blockJoules / 300).rounded()))
        #expect(bests.twentyMinutes != nil)
        #expect(RideBests.bests(Self.recording(power: Array(repeating: 250, count: 100))).fiveMinutes == nil)
        #expect(RideBests.bests(Self.recording(power: [nil, nil, nil, nil, nil, nil])).fiveSeconds == nil)
    }

    @Test("Gaps count as 0 W; a heart rate counts only when held for 5 s")
    func sr_39fe776e_ak_cc3v_gapsAndHeartRate() {
        // A gap inside the only 5-s window pulls it down instead of being skipped.
        #expect(RideBests.bests(Self.recording(power: [300, 300, nil, 300, 300])).fiveSeconds == 240)
        // One spike to 210 doesn't count; 178 held for 5 s does.
        let heartRate: [Int?] = [170, 210, 172, 178, 178, 178, 178, 178, 175, nil, 190, 190, 190, 190]
        #expect(RideBests.bests(Self.recording(power: [], heartRate: heartRate)).maxHeartRate == 178)
    }

    @Test("Suggestions: only above entered values, FTP from 95 % of 20 min, max HR")
    func sr_39fe776e_ak_zydt_suggestions() {
        let bests = RideBests.Bests(
            fiveSeconds: 900, oneMinute: 400, fiveMinutes: 330, twentyMinutes: 290, maxHeartRate: 192
        )
        let profile = PowerProfile(
            sprintWatts: 950, anaerobicWatts: 380, mapWatts: 330, thresholdWatts: 270, maxHeartRate: 190
        )
        let suggestions = RideBests.suggestions(bests, profile: profile, riddenAt: rideStart)
        #expect(suggestions == [
            .init(value: .power(.anaerobic), current: 380, suggested: 400),
            // 0.95 × 290 = 275.5 → 276.
            .init(value: .power(.threshold), current: 270, suggested: 276),
            .init(value: .maxHeartRate, current: 190, suggested: 192)
        ])
        // Values that aren't entered get no suggestion, nor does a missing profile.
        #expect(RideBests.suggestions(bests, profile: PowerProfile(mapWatts: 300), riddenAt: rideStart)
            == [.init(value: .power(.map), current: 300, suggested: 330)])
        #expect(RideBests.suggestions(bests, profile: nil, riddenAt: rideStart).isEmpty)
    }

    @Test("A ride from before the profile's test date suggests nothing")
    func sr_39fe776e_ak_zydt_olderRide() {
        let bests = RideBests.Bests(fiveMinutes: 330)
        let tested = PowerProfile(mapWatts: 300, testedAt: rideStart.addingTimeInterval(86_400))
        #expect(RideBests.suggestions(bests, profile: tested, riddenAt: rideStart).isEmpty)
        let earlier = PowerProfile(mapWatts: 300, testedAt: rideStart.addingTimeInterval(-86_400))
        #expect(RideBests.suggestions(bests, profile: earlier, riddenAt: rideStart).count == 1)
    }

    @Test("Applying sets the value, moves the test date to the ride and keeps the ride's other suggestions")
    func sr_39fe776e_ak_cfm0_apply() {
        let bests = RideBests.Bests(oneMinute: 400, fiveMinutes: 330)
        let profile = PowerProfile(anaerobicWatts: 380, mapWatts: 300, testedAt: rideStart.addingTimeInterval(-86_400))
        let suggestions = RideBests.suggestions(bests, profile: profile, riddenAt: rideStart)
        #expect(suggestions.count == 2)
        let updated = RideBests.apply(suggestions[1], to: profile, riddenAt: rideStart)
        #expect(updated.mapWatts == 330)
        #expect(updated.anaerobicWatts == 380)
        #expect(updated.testedAt == rideStart)
        #expect(RideBests.suggestions(bests, profile: updated, riddenAt: rideStart)
            == [.init(value: .power(.anaerobic), current: 380, suggested: 400)])
        // The test date never moves back.
        let later = PowerProfile(mapWatts: 300, testedAt: rideStart.addingTimeInterval(3_600))
        let heartRate = RideBests.Suggestion(value: .maxHeartRate, current: 180, suggested: 185)
        #expect(RideBests.apply(heartRate, to: later, riddenAt: rideStart).testedAt == later.testedAt)
        #expect(RideBests.apply(heartRate, to: later, riddenAt: rideStart).maxHeartRate == 185)
    }

    @Test("The summary and the export carry the bests")
    func sr_39fe776e_ak_cfm0_summaryAndExport() {
        let samples = Self.ride()
        let result = RideResult(
            source: .trainer, startedAt: rideStart, finishedAt: rideStart.addingTimeInterval(1_500),
            durationSeconds: 1_500, avgPower: 230, avgHeartRate: nil,
            segments: [RideResult.Segment(index: 0, seconds: 1_500, skipped: false)]
        )
        let summary = RideAnalysis.summarize(result: result, planned: [], samples: samples, profile: nil)
        #expect(summary.bests.fiveSeconds == 900)
        let exported = InterchangeRidePlan.result(from: result, samples: samples)
        #expect(exported.bests?.fiveSecondsWatts == 900)
        #expect(exported.bests?.oneMinuteWatts == 400)
        #expect(exported.bests?.twentyMinutesWatts == summary.bests.twentyMinutes)
        #expect(InterchangeRidePlan.result(from: result).bests == nil)
    }
}
