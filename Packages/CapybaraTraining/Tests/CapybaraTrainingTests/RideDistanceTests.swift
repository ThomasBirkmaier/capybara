import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #479: the trainer's speed from Indoor Bike Data, recorded per second, summed into the
/// ride's distance and written into the FIT file Strava reads; the file is named after the ride.
@Suite("RideDistance")
@MainActor
struct RideDistanceTests {

    /// 2026-11-22 10:00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_795_341_600)

    private static func value(_ value: Double) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: .pedals)
    }

    /// `seconds` seconds at 200 W and `kmh`.
    private static func recording(seconds: Int, kmh: Double?) -> RideSamples {
        var samples = RideSamples()
        for second in 0..<seconds {
            samples.record(
                second: second, power: value(200), cadence: nil, heartRate: nil, speedKmh: kmh
            )
        }
        return samples
    }

    @Test("Indoor Bike Data: the speed is read when the more-data bit is clear")
    func sr_c564f00b_ak_cf3b_parsesSpeed() throws {
        // Flags 0x0044: speed (36.00 km/h), cadence 88 rpm, power 230 W.
        let full = Data([0x44, 0x00, 0x10, 0x0E, 0xB0, 0x00, 0xE6, 0x00])
        let parsed = try #require(IndoorBikeData.parse(full))
        #expect(parsed.speedKmh == 36)
        #expect(parsed.cadence == 88)
        #expect(parsed.watts == 230)
        // Flags 0x0045: "more data", so no speed field; cadence comes first.
        let more = Data([0x45, 0x00, 0xB0, 0x00, 0xE6, 0x00])
        let continued = try #require(IndoorBikeData.parse(more))
        #expect(continued.speedKmh == nil)
        #expect(continued.cadence == 88)
        #expect(continued.watts == 230)
    }

    @Test("Fusion: only the trainer's speed counts, and it goes stale like any value")
    func sr_c564f00b_ak_qrk6_fusionSpeed() {
        let kickr = UUID()
        let pedals = UUID()
        var fusion = RideSensorFusion()
        fusion.ingest(.bike(.init(speedKmh: 30)), from: pedals, role: .powerMeter, at: 0)
        #expect(fusion.speedKmh(at: 0.5) == nil)
        fusion.ingest(.bike(.init(speedKmh: 32.5, watts: 220)), from: kickr, role: .trainer, at: 1)
        #expect(fusion.speedKmh(at: 2) == 32.5)
        #expect(fusion.speedKmh(at: 1 + RideLiveReadings.staleAfter + 0.1) == nil)
        fusion.drop(kickr, role: .trainer)
        #expect(fusion.speedKmh(at: 1.5) == nil)
    }

    @Test("The recorder writes the speed per second; the distance sums it")
    func sr_3074cc48_ak_zy0n_recordsDistance() {
        var recorder = RideRecorder(dayID: UUID())
        // One tick per second, as the ride screen and the notifications drive it.
        for second in 0..<10 {
            recorder.advance(to: Double(second) + 0.5, speedKmh: 36) { _ in nil }
        }
        #expect(recorder.samples.count == 10)
        #expect(recorder.samples.speed.allSatisfy { $0 == 3_600 })
        // 10 s at 10 m/s.
        #expect(abs((recorder.samples.distanceMeters ?? 0) - 100) < 0.001)
        #expect(Self.recording(seconds: 5, kmh: nil).distanceMeters == nil)
    }

    @Test("The speed survives the file; a version 2 file reads without one")
    func sr_3074cc48_ak_zy0n_binaryFormat() throws {
        var samples = Self.recording(seconds: 3, kmh: 27.36)
        samples.record(second: 3, power: Self.value(200), cadence: nil, heartRate: nil)
        let data = samples.encoded()
        #expect(data.first == 4)
        let decoded = try #require(RideSamples(data: data))
        #expect(decoded == samples)
        #expect(decoded.speed == [2_736, 2_736, 2_736, nil])

        // Version 2 is version 4 without the speed and balance series.
        var old = Data(data.prefix(data.count - samples.count * 4))
        old[0] = 2
        let legacy = try #require(RideSamples(data: old))
        #expect(legacy.power == samples.power)
        #expect(legacy.speed == [nil, nil, nil, nil])
        #expect(legacy.distanceMeters == nil)
    }

    @Test("The summary carries the distance")
    func sr_3074cc48_ak_q7jf_summaryDistance() {
        let result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(20),
            durationSeconds: 20, avgPower: 200, avgHeartRate: nil
        )
        let summary = RideAnalysis.summarize(
            result: result, planned: [], samples: Self.recording(seconds: 20, kmh: 36), profile: nil
        )
        #expect(abs((summary.distanceMeters ?? 0) - 200) < 0.001)
    }

    @Test("FIT: records carry speed and running distance; lap and session the total")
    func sr_575e01da_ak_bz1b_fitDistance() throws {
        let result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(4),
            durationSeconds: 4, avgPower: 200, avgHeartRate: nil,
            segments: [RideResult.Segment(index: 0, seconds: 4, skipped: false)]
        )
        let workout = try #require(RideFitBuilder.workout(
            result: result, samples: Self.recording(seconds: 4, kmh: 36)
        ))
        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        let records = file.messages(20)
        // 10 m/s: 10 000 mm/s per record, 10 m (1 000 cm) more each second.
        #expect(records.map { $0.fields[6] } == [10_000, 10_000, 10_000, 10_000])
        #expect(records.map { $0.fields[5] } == [1_000, 2_000, 3_000, 4_000])
        let session = try #require(file.messages(18).first)
        #expect(session.fields[9] == 4_000)
        #expect(session.fields[14] == 10_000)
        #expect(file.messages(19).first?.fields[9] == 4_000)
    }

    @Test("FIT without a speed leaves the distance fields invalid")
    func sr_575e01da_ak_bz1b_fitWithoutSpeed() throws {
        let result = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(4),
            durationSeconds: 4, avgPower: 200, avgHeartRate: nil
        )
        let workout = try #require(RideFitBuilder.workout(
            result: result, samples: Self.recording(seconds: 4, kmh: nil)
        ))
        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        #expect(file.messages(20).allSatisfy { $0.fields[5] == nil && $0.fields[6] == nil })
        #expect(file.messages(18).first?.fields[9] == nil)
    }

    @Test("The FIT file is named after the ride; the exchange copy keeps the dated name")
    func sr_575e01da_ak_bz1b_fileNames() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        day.date = start
        context.insert(day)
        let utc = try #require(TimeZone(identifier: "UTC"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        #expect(FitExportSource.fileName(for: day, calendar: calendar) == "capybara-ride-2026-11-22.fit")
        day.rideName = "Endurance 60 min"
        #expect(FitExportSource.fileName(for: day, calendar: calendar) == "Endurance 60 min.fit")
        #expect(FitExportSource.archiveFileName(for: day, calendar: calendar) == "capybara-ride-2026-11-22.fit")
        day.rideName = "  2×8 30/15: hard  "
        #expect(FitExportSource.fileName(for: day, calendar: calendar) == "2×8 30-15- hard.fit")
    }
}
