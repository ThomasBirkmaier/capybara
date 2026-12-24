import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The fixes of the data and calculation-core review (M1, N1, N2, N5, N6, N9): each pins the
/// number the review found wrong.
@MainActor
@Suite("Calculation core review")
struct CalculationCoreReviewTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    // MARK: - M1: one way to measure an imported ride

    @Test("Smart recording: the cached bests and NP match the activity page")
    func sr_c6ea11f9_ak_yyp5_smartRecordingBests() throws {
        // 20 minutes at a constant 250 W, one value every 3 seconds.
        let points = stride(from: 0, through: 1_200, by: 3).map { second in
            ActivityPoint(time: start.addingTimeInterval(TimeInterval(second)), power: 250)
        }
        let series = ActivitySeries(points: points, start: start)
        let container = try TestSchema.makeContainer()
        let activity = ExternalActivity()
        activity.startDate = start
        activity.elapsedSeconds = 1_200
        activity.seriesData = try series.encoded()
        container.mainContext.insert(activity)

        let cached = RideFigureCache.figures(of: activity)
        let page = ActivityAnalysis.summarize(figures: activity.figures, series: series, profile: nil)
        #expect(cached.twentyMinutes == 250)
        #expect(cached.fiveMinutes == 250)
        #expect(cached.twentyMinutes == page.bests.twentyMinutes)
        #expect(cached.normalizedPower.map { Int($0.rounded()) } == page.normalizedPower.map { Int($0.rounded()) })
        #expect(abs((cached.normalizedPower ?? 0) - 250) < 0.5)
    }

    /// Code review E7: before its fingerprint is stored, an imported ride gives the load, time
    /// and curve caches what the stored fingerprint gives them afterwards, so the numbers don't
    /// move when the background pass is done.
    @Test("An unprinted ride reads like its stored fingerprint in all three caches")
    func sr_a9c8703d_ak_vbd8_unprintedRideReadsLikeStored() throws {
        let points = (0..<1_500).map { (second: Int) -> ActivityPoint in
            let power: Int? = second % 50 == 0 ? nil : 180 + (second / 60) * 6
            let heartRate: Int = 120 + second / 30
            return ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), heartRate: heartRate, power: power
            )
        }
        let series = ActivitySeries(points: points, start: start)
        let container = try TestSchema.makeContainer()
        func activity() throws -> ExternalActivity {
            let activity = ExternalActivity()
            activity.startDate = start
            activity.elapsedSeconds = 1_500
            activity.seriesData = try series.encoded()
            container.mainContext.insert(activity)
            return activity
        }
        let unprinted = try activity()
        let printed = try activity()
        printed.fingerprintData = RideFingerprint.make(seriesData: try series.encoded(), distanceMeters: nil)
        let profile = PowerProfile(thresholdWatts: 250, maxHeartRate: 190)

        #expect(unprinted.fingerprint == nil)
        #expect(RideFigureCache.figures(of: unprinted) == RideFigureCache.figures(of: printed))
        #expect(RideCurveCache.curve(of: unprinted) == RideCurveCache.curve(of: printed))
        #expect(!RideCurveCache.curve(of: unprinted).isEmpty)
        #expect(RideIntensityCache.split(of: unprinted, seconds: 1_500, profile: profile)
            == RideIntensityCache.split(of: printed, seconds: 1_500, profile: profile))
    }

    // MARK: - N1: no RPE, no computed weight

    @Test("A row without an RPE gets no suggested weight")
    func sr_16dd3940_ak_t6hy_noRPENoSuggestion() {
        #expect(WeightSuggestion.range(oneRM: 180, reps: 5, targetRPE: 0) == nil)
        #expect(WeightSuggestion.range(oneRM: 180, reps: 5, targetRPE: 8) != nil)
    }

    @Test("More-weight progression leaves a row without an RPE without one")
    func sr_091e5274_ak_wm0g_progressionKeepsMissingRPE() {
        var config = ProgressionConfig()
        config.rirDelta = -0.5  // one RPE harder per two iterations
        let base = ProgressionGenerator.ExercisePlan(
            plannedSets: 2, plannedReps: 5, targetRPE: 0, plannedWeightManual: nil, isMainLift: true,
            setPlans: [SetPlan(reps: 5, rpe: 0), SetPlan(reps: 5, rpe: 7)]
        )
        let next = ProgressionGenerator.plan(base: base, type: .moreWeight, config: config, iteration: 2)
        #expect(next.targetRPE == 0)
        #expect(next.setPlans.map(\.rpe) == [0, 8])
    }

    // MARK: - N2: a 1RM counts for the day it was entered on

    @Test("A 1RM entered at noon governs that day's training at 00:00")
    func sr_2cd6cf61_ak_qjy1_sameDayOneRepMax() throws {
        let container = try TestSchema.makeContainer()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10)))
        let earlier = StrengthSnapshot()
        earlier.effectiveDate = try #require(calendar.date(byAdding: .day, value: -30, to: day))
        let noon = StrengthSnapshot()
        noon.effectiveDate = day.addingTimeInterval(12 * 3_600)
        let tomorrow = StrengthSnapshot()
        tomorrow.effectiveDate = day.addingTimeInterval(36 * 3_600)
        for snapshot in [earlier, noon, tomorrow] { container.mainContext.insert(snapshot) }

        let snapshots = [earlier, noon, tomorrow]
        #expect(PhysiologyResolver.snapshot(for: day, in: snapshots, calendar: calendar) === noon)
        #expect(PhysiologyResolver.snapshot(onOrBefore: day, in: [tomorrow], calendar: calendar) == nil)
        #expect(PhysiologyResolver.snapshot(for: day, in: [tomorrow], calendar: calendar) === tomorrow)
    }

    // MARK: - N5: two points on one second

    @Test("Two points on one second merge field by field")
    func sr_c6ea11f9_ak_yr4p_pointsOnOneSecondMerge() {
        let points = [
            ActivityPoint(time: start, latitude: 48.1, longitude: 11.5, heartRate: 140, power: 210),
            // A second point within the same second carries only cadence and a new power.
            ActivityPoint(time: start.addingTimeInterval(0.4), cadence: 88, power: 215)
        ]
        let series = ActivitySeries(points: points, start: start)
        #expect(series.count == 1)
        #expect(series.power == [215])
        #expect(series.heartRate == [140])
        #expect(series.cadence == [88])
        #expect(series.coordinate(at: 0) != nil)
    }

    // MARK: - N6: a value JSON can't hold never erases the stored one

    @Test("An unencodable 1RM keeps the stored table instead of clearing it")
    func sr_6851ece1_ak_t932_unencodableValueKeepsStored() throws {
        let container = try TestSchema.makeContainer()
        let snapshot = StrengthSnapshot()
        container.mainContext.insert(snapshot)
        let squat = UUID()
        snapshot.oneRepMaxes = [squat: 180]
        snapshot.oneRepMaxes = [squat: .nan]
        #expect(snapshot.oneRepMaxes == [squat: 180])
    }

    @Test("A number JSON can't hold doesn't fail the whole backup")
    func sr_33cd5582_ak_t11m_backupSurvivesNaN() throws {
        let container = try TestSchema.makeContainer()
        TrainingBackupFixture.populate(container.mainContext)
        let set = try #require(try container.mainContext.fetch(FetchDescriptor<LoggedSet>()).first)
        set.weight = .nan
        let backup = try TrainingBackupBuilder.build(context: container.mainContext, appVersion: "test")
        #expect(backup.loggedSets.contains { $0.weight.isNaN })
        // Written as a string, read back; code review E6: as 0, so no screen meets it.
        let decoded = try TrainingBackup.decode(backup.encoded())
        #expect(decoded.loggedSets.count == backup.loggedSets.count)
        #expect(decoded.loggedSets.allSatisfy { $0.weight.isFinite })
    }

    // MARK: - N9: training load

    @Test("The curve starts at the mean load of its first weeks, not at 0")
    func sr_2cd6cf61_ak_rw7r_curveStartsWarm() throws {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        // The same load every day for seven weeks: fitness and fatigue sit on it from the first
        // day, form at 0.
        let sessions = (0..<50).map { day in
            TrainingLoad.Session(
                id: UUID(), date: start.addingTimeInterval(Double(day) * 86_400), kind: .ride,
                method: .sessionRPE, seconds: 3_600, load: 60
            )
        }
        let days = TrainingLoad.days(sessions, now: start.addingTimeInterval(49 * 86_400), calendar: calendar)
        #expect(days.count == 50)
        #expect(days.allSatisfy { abs($0.fitness - 60) < 0.0001 && abs($0.form) < 0.0001 })
        // A single first session counts as one day's load in six weeks, not six weeks of it.
        let single = TrainingLoad.days(Array(sessions.prefix(1)), now: start, calendar: calendar)
        #expect(abs((single.first?.fitness ?? 0) - (60.0 / 42 + (60 - 60.0 / 42) / 42)) < 0.0001)
    }

    @Test("A clock change at midnight doesn't drop a day of the curve")
    func sr_2cd6cf61_ak_rw7r_midnightClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        // Chile moves its clocks forward at midnight (2024-09-08 00:00 doesn't exist).
        calendar.timeZone = try #require(TimeZone(identifier: "America/Santiago"))
        func noon(_ day: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: 2024, month: 9, day: day, hour: 12)))
        }
        let sessions = try [6, 8, 9, 10].map { day in
            TrainingLoad.Session(
                id: UUID(), date: try noon(day), kind: .strength, method: .sessionRPE, seconds: 3_600, load: 50
            )
        }
        let days = TrainingLoad.days(sessions, now: try noon(11), calendar: calendar)
        #expect(days.map { calendar.component(.day, from: $0.date) } == [6, 7, 8, 9, 10, 11])
        #expect(days.reduce(0) { $0 + $1.total } == 200)
    }

    @Test("A skipped strength day doesn't count, whatever was logged on it")
    func sr_2cd6cf61_ak_gpd5_skippedStrengthDay() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let exercise = Exercise()
        exercise.name = "Squat"
        exercise.kind = .mainLift
        context.insert(exercise)
        let day = TrainingDay()
        day.date = start
        day.status = .skipped
        context.insert(day)
        let slot = PlannedExercise()
        slot.exercise = exercise
        slot.plannedSets = 1
        slot.day = day
        context.insert(slot)
        let set = LoggedSet()
        set.reps = 5
        set.weight = 100
        set.exercise = slot
        context.insert(set)
        #expect(TrainingLoad.strengthSession(day, exercises: [exercise]) == nil)
        day.status = .completed
        #expect(TrainingLoad.strengthSession(day, exercises: [exercise]) != nil)
    }
}
