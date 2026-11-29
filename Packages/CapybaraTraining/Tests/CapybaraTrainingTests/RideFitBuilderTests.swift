import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// `RideFitBuilder` (issue #451): a ridden cycling day → the indoor-ride FIT file Strava imports,
/// read back through `FitTestDecoder`: the 1 Hz records, a lap per ridden segment, the session
/// window and energy, and a manual log without records.
@Suite("RideFitBuilder")
@MainActor
struct RideFitBuilderTests {

    /// 2026-11-22 10:00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_795_341_600)

    private static let plan = [
        RideSegment(name: "Warm-up", seconds: 4, mode: .free),
        RideSegment(name: "Hard", seconds: 4, mode: .erg, power: .init(290, 310)),
        RideSegment(name: "Never reached", seconds: 60, mode: .free)
    ]

    private static func value(_ value: Double, _ source: RideSensorSource) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: source)
    }

    private static func recording() -> RideSamples {
        var samples = RideSamples()
        let power = [150, 150, 150, 150, 300, 300, 300, 300]
        for (second, watts) in power.enumerated() {
            samples.record(
                second: second, power: value(Double(watts), .pedals), cadence: value(90, .pedals),
                heartRate: second == 0 ? nil : value(Double(130 + second), .strap)
            )
        }
        return samples
    }

    private func fitTime(_ date: Date) -> UInt64 {
        UInt64(date.timeIntervalSince1970 - 631_065_600)
    }

    @Test("A recorded ride: a record per second, a lap per ridden segment, its window and energy")
    func sr_575e01da_ak_nv0s_recordedRide() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = Self.plan
        context.insert(day)
        #expect(RideFitBuilder.workout(for: day) == nil)
        #expect(!FitExportSource.isAvailable(for: day))

        let samples = Self.recording()
        // Ridden 8 s, ended with the third segment barely begun, after 2 s of pause.
        let result = RideDayActions.result(
            planned: Self.plan,
            origin: .live(skips: [], endedAt: 8, startedAt: start, samples: samples),
            entry: .init(durationSeconds: 8), now: start.addingTimeInterval(10)
        )
        RideDayActions.finish(day, result: result, recording: samples, context: context)
        #expect(FitExportSource.isAvailable(for: day))

        let workout = try #require(FitExportSource.workout(for: day))
        #expect(workout.activity == .indoorCycling)
        #expect(workout.start == start)
        #expect(workout.end == start.addingTimeInterval(10))
        #expect(workout.timerSeconds == 8)
        #expect(workout.calories == 2)   // 1.8 kJ
        #expect(workout.samples.count == 8)
        #expect(workout.laps.map(\.start) == [start, start.addingTimeInterval(4)])
        #expect(workout.laps.map(\.end) == [start.addingTimeInterval(4), start.addingTimeInterval(10)])
        #expect(workout.laps.map(\.timerSeconds) == [4, 4])

        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        let records = file.messages(20)
        #expect(records.map { $0.fields[7] } == [150, 150, 150, 150, 300, 300, 300, 300])
        #expect(records.first?.fields[3] == nil)
        #expect(records.map { $0.fields[253] } == (0..<8).map { fitTime(start) + UInt64($0) })
        let session = try #require(file.messages(18).first)
        #expect(session.fields[5] == 2)
        #expect(session.fields[6] == 6)
        #expect(session.fields[20] == 225)
        #expect(session.fields[18] == 90)
        #expect(session.fields[26] == 2)
        // The boundary second belongs to the second lap only.
        #expect(file.messages(19).map { $0.fields[19] } == [150, 300])
        #expect(FitExportSource.fileName(for: day, calendar: Self.utc) == "capybara-ride-2026-11-22.fit")
    }

    @Test("FIT-1: records and laps sit on their real time, a pause where it happened")
    func sr_575e01da_ak_nv0s_pausesInPlace() throws {
        let samples = Self.recording()
        // 8 s ridden with a 5 s pause after the first 4 s (at the lap boundary), ended at once.
        var result = RideDayActions.result(
            planned: Self.plan,
            origin: .live(
                skips: [], endedAt: 8, startedAt: start, samples: samples, pauses: [.init(start: 4, seconds: 5)]
            ),
            entry: .init(durationSeconds: 8), now: start.addingTimeInterval(13)
        )
        let workout = try #require(RideFitBuilder.workout(result: result, samples: samples))
        #expect(workout.samples.map(\.time) == ([0, 1, 2, 3, 9, 10, 11, 12] as [TimeInterval]).map { start.addingTimeInterval($0) })
        #expect(workout.laps.map(\.start) == [start, start.addingTimeInterval(9)])
        #expect(workout.laps.map(\.end) == [start.addingTimeInterval(4), start.addingTimeInterval(13)])
        #expect(workout.laps.map(\.timerSeconds) == [4, 4])
        // A pause in the middle of a lap stretches that lap on the clock.
        result.pauses = [.init(start: 2, seconds: 3)]
        let mid = try #require(RideFitBuilder.workout(result: result, samples: samples))
        #expect(mid.samples.map(\.time) == ([0, 1, 5, 6, 7, 8, 9, 10] as [TimeInterval]).map { start.addingTimeInterval($0) })
        #expect(mid.laps.map(\.start) == [start, start.addingTimeInterval(7)])
        #expect(mid.laps.first?.end == start.addingTimeInterval(7))
    }

    @Test("A manual log: no records, the logged averages and energy from average power × time")
    func sr_575e01da_ak_zrbn_manualLog() throws {
        let result = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(3_600),
            durationSeconds: 3_600, avgPower: 180, avgHeartRate: 138,
            segments: [.init(index: 0, seconds: 3_600, skipped: false)]
        )
        let workout = try #require(RideFitBuilder.workout(result: result, samples: nil))
        #expect(workout.samples.isEmpty)
        #expect(workout.calories == 648)
        #expect(workout.laps.count == 1)

        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        #expect(file.messages(20).isEmpty)
        let session = try #require(file.messages(18).first)
        #expect(session.fields[20] == 180)
        #expect(session.fields[16] == 138)
        #expect(session.fields[11] == 648)
        #expect(session.fields[8] == 3_600_000)
    }

    @Test("Seconds without any value are left out; a ride without power has no energy")
    func sr_575e01da_ak_zrbn_gapsAndNoEnergy() throws {
        var samples = RideSamples()
        samples.record(second: 0, power: nil, cadence: nil, heartRate: Self.value(120, .strap))
        samples.record(second: 2, power: nil, cadence: nil, heartRate: Self.value(122, .strap))
        let records = RideFitBuilder.records(of: samples, from: start, seconds: 3)
        #expect(records.map(\.time) == [start, start.addingTimeInterval(2)])
        // The recording is cut to the ridden time.
        #expect(RideFitBuilder.records(of: samples, from: start, seconds: 1).count == 1)

        let result = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(600), durationSeconds: 600
        )
        #expect(RideFitBuilder.calories(result, records: records) == nil)
        #expect(try #require(RideFitBuilder.workout(result: result, samples: nil)).laps.isEmpty)
    }

    @Test("A duration corrected shorter cuts the laps, the records and the energy to it")
    func sr_575e01da_ak_zrbn_shortenedRide() throws {
        var samples = RideSamples()
        for second in 0..<10 {
            samples.record(second: second, power: Self.value(200, .pedals), cadence: nil, heartRate: nil)
        }
        var result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(6), durationSeconds: 6,
            segments: [.init(index: 0, seconds: 4, skipped: false), .init(index: 1, seconds: 6, skipped: false)]
        )
        result.kilojoules = 2
        let workout = try #require(RideFitBuilder.workout(result: result, samples: samples))
        #expect(workout.samples.count == 6)
        #expect(workout.laps.map(\.timerSeconds) == [4, 2])
        #expect(workout.laps.last?.end == start.addingTimeInterval(6))
        #expect(workout.calories == 1)   // 1.2 kJ in the ridden 6 s
    }

    @Test("A recorded ride without a strap keeps the heart rate the rider typed in")
    func sr_575e01da_ak_zrbn_typedHeartRate() throws {
        var result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(4), durationSeconds: 4,
            avgHeartRate: 140
        )
        result.avgPower = 999
        var samples = RideSamples()
        for second in 0..<4 {
            samples.record(second: second, power: Self.value(200, .pedals), cadence: nil, heartRate: nil)
        }
        let workout = try #require(RideFitBuilder.workout(result: result, samples: samples))
        let session = try #require(try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
            .messages(18).first)
        #expect(session.fields[16] == 140)
        #expect(session.fields[20] == 200)   // the records win over the stored average
    }

    @Test("A strength day still goes through the strength builder")
    func sr_0ae62754_ak_s115_strengthDay() throws {
        let container = try TestSchema.makeContainer()
        let day = TrainingDay()
        day.date = start
        day.status = .completed
        day.startedAt = start
        day.durationSeconds = 1_500
        container.mainContext.insert(day)
        #expect(!day.isCycling)
        #expect(FitExportSource.isAvailable(for: day))
        #expect(try #require(FitExportSource.workout(for: day)).activity == .strengthTraining)
        #expect(FitExportSource.fileName(for: day).hasPrefix("capybara-strength-"))
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
}
