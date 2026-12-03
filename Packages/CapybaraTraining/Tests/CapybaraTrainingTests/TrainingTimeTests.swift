import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #632: training time per year, month and week — the periods, the comparison with the
/// period before, the split of a ride by intensity and the reading from the models.
@Suite("TrainingTime")
@MainActor
struct TrainingTimeTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? Date()
    }

    private func strength(_ date: Date, minutes: Double = 60) -> TrainingTime.Entry {
        TrainingTime.Entry(date: date, kind: .strength, seconds: minutes * 60)
    }

    private func ride(_ date: Date, minutes: Double = 60, km: Double? = nil, indoor: Bool = false) -> TrainingTime.Entry {
        TrainingTime.Entry(
            date: date, kind: .ride, seconds: minutes * 60, intensity: [minutes * 60, 0, 0, 0],
            distanceMeters: km.map { $0 * 1_000 }, indoor: indoor
        )
    }

    // MARK: - Periods

    @Test("a month runs over the weeks whose Thursday falls in it")
    func sr_d169a2f1_ak_jmn3_monthWeeks() {
        let november = TrainingTime.period(.month, containing: day(2026, 11, 25), calendar: calendar)
        #expect(november.start == day(2026, 11, 2, hour: 0))
        #expect(november.end == day(2026, 11, 30, hour: 0))
        #expect(TrainingTime.bucketIntervals(.month, of: november, calendar: calendar).count == 4)
        // Monday 30 November belongs to the week of Thursday 3 December.
        let december = TrainingTime.period(.month, containing: day(2026, 11, 30), calendar: calendar)
        #expect(december.start == day(2026, 11, 30, hour: 0))
        // October 2026 starts in September: its first Thursday is 1 October.
        let october = TrainingTime.period(
            .month, containing: TrainingTime.step(.month, from: day(2026, 11, 25), by: -1, calendar: calendar),
            calendar: calendar
        )
        #expect(october.start == day(2026, 9, 28, hour: 0))
        #expect(october.end == november.start)
    }

    @Test("years hold twelve months, weeks seven days from Monday, also across the new year")
    func sr_d169a2f1_ak_jmn3_yearsAndWeeks() {
        let year = TrainingTime.period(.year, containing: day(2026, 6, 1), calendar: calendar)
        #expect(TrainingTime.bucketIntervals(.year, of: year, calendar: calendar).count == 12)
        let firstWeek = TrainingTime.period(.week, containing: day(2026, 1, 1), calendar: calendar)
        #expect(firstWeek.start == day(2025, 12, 29, hour: 0))
        #expect(TrainingTime.bucketIntervals(.week, of: firstWeek, calendar: calendar).count == 7)
        let next = TrainingTime.step(.week, from: day(2026, 1, 1), by: 1, calendar: calendar)
        #expect(TrainingTime.period(.week, containing: next, calendar: calendar).start == day(2026, 1, 5, hour: 0))
    }

    // MARK: - Summary

    @Test("a running year is compared with the same stretch of the year before")
    func sr_d169a2f1_ak_c7cp_runningYear() throws {
        let entries = [
            strength(day(2025, 3, 1)), ride(day(2025, 6, 1), minutes: 120, km: 60),
            ride(day(2025, 12, 1), minutes: 90),                  // after the compared stretch
            strength(day(2026, 3, 1)), ride(day(2026, 6, 1), km: 30, indoor: true),
            ride(day(2026, 12, 20))                               // after now: left out
        ]
        let now = day(2026, 11, 25)
        let summary = TrainingTime.summary(entries: entries, scale: .year, anchor: now, now: now, calendar: calendar)
        #expect(summary.totals.totalSeconds == 2 * 3_600)
        #expect(summary.totals.distanceMeters == 30_000)
        #expect(summary.totals.indoorShare == 1)
        let previous = try #require(summary.previous)
        #expect(previous.totalSeconds == 3 * 3_600)              // without December 2025
        #expect(summary.isRunning)
        #expect(summary.lastYear?.count == 12)
        let lastYear = try #require(summary.lastYear)
        #expect(lastYear[11] == 90 * 60)                         // the mark shows the whole month
        #expect(summary.buckets[11].isFuture)
        #expect(summary.canGoBack)
        #expect(!summary.canGoForward)
    }

    @Test("a finished period is compared whole, and the first one has nothing to compare with")
    func sr_d169a2f1_ak_c7cp_finishedAndFirst() throws {
        let entries = [strength(day(2025, 3, 1)), strength(day(2026, 3, 2)), strength(day(2026, 3, 29))]
        let now = day(2026, 11, 25)
        let march = TrainingTime.summary(
            entries: entries, scale: .month, anchor: day(2026, 3, 15), now: now, calendar: calendar
        )
        #expect(!march.isRunning)
        #expect(march.previous?.strengthSessions == 0)
        #expect(march.totals.strengthSessions == 2)
        #expect(march.canGoForward)
        let first = TrainingTime.summary(entries: entries, scale: .year, anchor: day(2025, 5, 1), now: now, calendar: calendar)
        #expect(first.previous == nil)
        #expect(first.lastYear == nil)
        #expect(!first.canGoBack)
    }

    // MARK: - Intensity

    @Test("a ride splits by power into easy, middle and hard, scaled to its time")
    func sr_d169a2f1_ak_xswk_powerIntensity() {
        let zones = TrainingZones.powerIntensityZones(profile: PowerProfile(thresholdWatts: 200))
        // 100 W is easy, 150 W middle, 250 W hard.
        let split = TrainingTime.intensity(
            seconds: 30, power: [100, 150, 250, nil], heartRate: [], powerZones: zones, heartRateZones: []
        )
        #expect(split == [10, 10, 10, 0])
    }

    @Test("without power the heart rate decides, without either the time has no data")
    func sr_d169a2f1_ak_xswk_heartRateFallback() {
        let profile = PowerProfile(thresholdWatts: 200, maxHeartRate: 200)
        let heart = TrainingZones.heartRateIntensityZones(profile: profile)
        let power = TrainingZones.powerIntensityZones(profile: profile)
        // 130 bpm (65 % of the maximum) is easy, 170 bpm (85 %) middle.
        let split = TrainingTime.intensity(
            seconds: 20, power: [nil, nil], heartRate: [130, 170], powerZones: power, heartRateZones: heart
        )
        #expect(split == [10, 10, 0, 0])
        let none = TrainingTime.intensity(seconds: 20, power: [], heartRate: [], powerZones: power, heartRateZones: heart)
        #expect(none == [0, 0, 0, 20])
    }

    @Test("without power and with an LTHR, easy ends at 84 % and hard starts at 100 % of it")
    func sr_d169a2f1_ak_jwjm_heartRateIntensityBands() {
        // #849, LTHR 163: 84 % = 136.92 bpm, 100 % = 163 bpm. Hard starts at the LTHR, not at the
        // start of heart-rate zone 5 (106 % = 172.78 bpm).
        let profile = PowerProfile(maxHeartRate: 183, thresholdHeartRate: 163)
        let heart = TrainingZones.heartRateIntensityZones(profile: profile)
        let split = TrainingTime.intensity(
            seconds: 60, power: [], heartRate: [120, 136, 137, 162, 163, 170],
            powerZones: [], heartRateZones: heart
        )
        #expect(split == [20, 20, 20, 0])
        // With only the maximum heart rate (200): below 70 % easy, from 90 % hard.
        let maximum = TrainingZones.heartRateIntensityZones(profile: PowerProfile(maxHeartRate: 200))
        let fromMaximum = TrainingTime.intensity(
            seconds: 40, power: [], heartRate: [139, 140, 179, 180], powerZones: [], heartRateZones: maximum
        )
        #expect(fromMaximum == [10, 20, 10, 0])
        #expect(TrainingZones.heartRateIntensityZones(profile: nil).isEmpty)
    }

    @Test("with power, easy ends at 75 % and hard starts at 105 % of the FTP")
    func sr_d169a2f1_ak_g3yc_powerIntensityBands() {
        // FTP 200: 75 % = 150 W, 105 % = 210 W.
        let zones = TrainingZones.powerIntensityZones(profile: PowerProfile(thresholdWatts: 200))
        let split = TrainingTime.intensity(
            seconds: 40, power: [149, 150, 209, 210], heartRate: [], powerZones: zones, heartRateZones: []
        )
        #expect(split == [10, 20, 10, 0])
        #expect(TrainingZones.powerIntensityZones(profile: nil).isEmpty)
    }

    // MARK: - Models

    @Test("strength and imported rides come with the load's times, zones of their day and distance")
    func sr_d169a2f1_ak_mhx6_fromModels() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.powerProfile = PowerProfile(thresholdWatts: 200, maxHeartRate: 190)
        context.insert(profile)

        let start = day(2025, 6, 2, hour: 10)
        let imported = ExternalActivity()
        imported.sport = .ride
        imported.startDate = start
        imported.elapsedSeconds = 3_600
        imported.movingSeconds = 3_600
        imported.distanceMeters = 30_000
        let points = (0..<120).map { second in
            ActivityPoint(time: start.addingTimeInterval(Double(second)), power: second < 60 ? 100 : 250)
        }
        imported.seriesData = try ActivitySeries(points: points, start: start).encoded()
        context.insert(imported)
        let run = ExternalActivity()
        run.sport = .run
        run.startDate = start
        run.elapsedSeconds = 1_800
        context.insert(run)

        let overview = TrainingLoad.overview(
            profile: profile, blocks: [], activities: [imported, run], exercises: [], snapshots: [],
            now: day(2025, 6, 3), calendar: calendar
        )
        let entries = TrainingTime.entries(
            sessions: overview.sessions, profile: profile, blocks: [], activities: [imported, run]
        )
        let entry = try #require(entries.first)
        #expect(entries.count == 1)                               // the run doesn't count
        #expect(entry.kind == .ride)
        #expect(entry.seconds == 3_600)
        #expect(entry.intensity == [1_800, 0, 1_800, 0])
        #expect(entry.distanceMeters == 30_000)
        #expect(!entry.indoor)
    }
}
