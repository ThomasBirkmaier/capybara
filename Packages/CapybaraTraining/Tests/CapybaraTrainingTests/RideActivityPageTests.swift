import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #628: a ride trained in Capybara opens on the same activity page as an imported one,
/// so its recording becomes an activity series and its result the file's summary; the page's
/// decoupling is measured like a Capybara ride's.
@Suite("RideActivityPage")
@MainActor
struct RideActivityPageTests {

    private static func value(_ value: Double, _ source: RideSensorSource) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: source)
    }

    /// 10 min at 170 W and 90 rpm; the heart rate drifts from 130 to 140 bpm halfway, the
    /// trainer reports 36 km/h, the pedals 48 % left. Seconds 100–104 are a gap.
    private static func recording() -> RideSamples {
        var samples = RideSamples()
        for second in 0..<600 where !(100..<105).contains(second) {
            samples.record(
                second: second, power: value(170, .pedals), cadence: value(90, .pedals),
                heartRate: value(second < 300 ? 130 : 140, .strap), speedKmh: 36, balanceLeft: 48
            )
        }
        return samples
    }

    @Test("A recording carries over second by second, with the speed summed up to a distance")
    func sr_e5b2ef5e_ak_tc92_conversion() {
        let series = ActivitySeries(rideSamples: Self.recording())
        #expect(series.count == 600)
        #expect(series.power[0] == 170)
        #expect(series.cadence[10] == 90)
        #expect(series.heartRate[299] == 130)
        #expect(series.heartRate[300] == 140)
        #expect(series.balance[0] == 480)
        // 36 km/h = 10 m/s = 10 000 mm/s.
        #expect(series.speed[0] == 10_000)
        #expect(series.power[102] == nil)
        #expect(series.speed[102] == nil)
        #expect(series.distance[102] == nil)
        // 595 ridden seconds at 10 m/s, in decimeters.
        #expect(series.distance[599] == 59_500)
        #expect(!series.hasRoute)
        #expect(series.altitude.allSatisfy { $0 == nil })
        #expect(series.lapStarts.isEmpty)
        // The series survives the stored form like an imported one.
        let decoded = try? ActivitySeries(data: series.encoded())
        #expect(decoded == series)
    }

    @Test("A recording without the trainer's speed has no distance")
    func sr_e5b2ef5e_ak_tc92_noSpeed() {
        var samples = RideSamples()
        for second in 0..<60 {
            samples.record(second: second, power: Self.value(200, .pedals), cadence: nil, heartRate: nil)
        }
        let series = ActivitySeries(rideSamples: samples)
        #expect(series.count == 60)
        #expect(series.distance.allSatisfy { $0 == nil })
        #expect(series.speed.allSatisfy { $0 == nil })
        let summary = ActivityAnalysis.summarize(figures: .init(), series: series, profile: nil)
        #expect(summary.distanceMeters == nil)
        #expect(summary.averageSpeed == nil)
    }

    @Test("The page measures a Capybara ride like an imported one, decoupling included")
    func sr_e5b2ef5e_ak_jjb7_summary() throws {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSamples = Self.recording()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(600), durationSeconds: 595,
            avgPower: 170.4, avgHeartRate: 135, segments: [RideResult.Segment(index: 0, seconds: 595, skipped: false)]
        )
        result.maxHeartRate = 140
        day.rideResult = result
        day.status = .completed

        let figures = day.rideFigures
        #expect(figures.elapsedSeconds == 595)
        #expect(figures.movingSeconds == 595)
        #expect(figures.averagePower == 170)
        #expect(figures.averageHeartRate == 135)
        #expect(figures.maxHeartRate == 140)
        #expect(figures.maxPower == nil)

        let series = try #require(day.rideActivitySeries)
        let summary = ActivityAnalysis.summarize(figures: figures, series: series, profile: nil)
        #expect(summary.movingSeconds == 595)
        #expect(summary.distanceMeters == 5_950)
        #expect(summary.averagePower == 170)
        #expect(summary.maxPower == 170)
        #expect(summary.balanceLeft == 48)
        #expect(summary.bests.power(window: 60) == 170)
        // The page fills the 5-second gap: 300 seconds at 130 bpm against 300 at 140,
        // (170/130 − 170/140) / (170/130) = 7.14 %.
        let decoupling = try #require(summary.decouplingPercent)
        #expect(abs(decoupling - 100.0 / 14) < 0.01)
    }

    @Test("A ridden day's page takes the values its result and its analysis stored")
    func sr_e5b2ef5e_ak_jjb7_riddenDay() throws {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSamples = Self.recording()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(600), durationSeconds: 595,
            avgPower: 170, avgHeartRate: 135, segments: [RideResult.Segment(index: 0, seconds: 595, skipped: false)]
        )
        result.normalizedPower = 180
        result.kilojoules = 101
        result.maxPower = 400
        day.rideResult = result
        day.status = .completed
        let profile = PowerProfile(thresholdWatts: 200, maxHeartRate: 190)
        let ride = try #require(RideAnalysis.summarize(day, profile: profile))

        let summary = ActivityAnalysis.summarize(ridden: day, ride: ride, profile: profile)
        #expect(summary.normalizedPower == 180)
        #expect(summary.kilojoules == 101)
        #expect(summary.maxPower == 400)
        #expect(summary.intensityFactor == 0.9)
        #expect(summary.bests == ride.bests)
        // RideAnalysis pairs the raw seconds, so the gap moves two 140 bpm seconds into the
        // first half: a little under the page's own 7.14 %.
        let decoupling = try #require(summary.decouplingPercent)
        #expect(decoupling == ride.decouplingPercent)
        #expect(abs(decoupling - 7.09) < 0.01)
        // Still measured by the page: the distance from the trainer's speed and the balance.
        #expect(summary.distanceMeters == 5_950)
        #expect(summary.balanceLeft == 48)

        // Without an analysis (or a recording) the page keeps its own measurement.
        let own = ActivityAnalysis.summarize(ridden: day, ride: nil, profile: profile)
        #expect(own.normalizedPower != 180)
        // The result's maximum is the file's summary, which wins either way.
        #expect(own.maxPower == 400)
    }

    @Test("A manual log has no series; its figures are what was typed in")
    func sr_e5b2ef5e_ak_jjb7_manualLog() {
        let day = TrainingDay()
        day.sessionType = .cycling
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        day.rideResult = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(3_600),
            durationSeconds: 3_600, avgPower: 180, avgHeartRate: nil
        )
        #expect(day.rideActivitySeries == nil)
        let summary = ActivityAnalysis.summarize(
            figures: day.rideFigures, series: nil, profile: PowerProfile(thresholdWatts: 200, maxHeartRate: 190)
        )
        #expect(summary.movingSeconds == 3_600)
        // No recording, no time in zones: the page leaves the card out instead of six 0′.
        #expect(summary.powerZoneSeconds.isEmpty)
        #expect(summary.heartRateZoneSeconds.isEmpty)
        #expect(summary.averagePower == 180)
        #expect(summary.averageHeartRate == nil)
        #expect(summary.decouplingPercent == nil)
    }

    @Test("Decoupling needs two minutes of power and heart rate together")
    func sr_e5b2ef5e_ak_jjb7_decouplingNeedsPairs() {
        let short = ActivityAnalysis.decoupling(
            power: Array(repeating: 200, count: 119), heartRate: Array(repeating: 140, count: 119)
        )
        #expect(short == nil)
        // Coasting seconds (0 W) stay out; steady power and heart rate don't drift.
        let power: [Int?] = Array(repeating: 200, count: 200) + Array(repeating: 0, count: 100)
        let steady = ActivityAnalysis.decoupling(power: power, heartRate: Array(repeating: 140, count: 300))
        #expect(steady == 0)
    }
}
