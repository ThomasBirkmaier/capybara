import Testing
import Foundation
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #495: the pedals' left/right balance, recorded per second, analysed per ride and
/// interval, written into the FIT file and the Claude export.
@Suite("RideBalance")
@MainActor
struct RideBalanceTests {

    private let start = Date(timeIntervalSince1970: 1_795_341_600)

    /// Warm-up 60 s, two 60-s intervals at 250–270 W with 60 s between: 240 s.
    private static let planned = [
        RideSegment(name: "Warm-up", seconds: 60, mode: .erg, power: .init(140, 160)),
        RideSegment(name: "Interval 1", seconds: 60, mode: .erg, power: .init(250, 270)),
        RideSegment(name: "Recovery", seconds: 60, mode: .erg, power: .init(120, 150)),
        RideSegment(name: "Interval 2", seconds: 60, mode: .erg, power: .init(250, 270))
    ]

    private static func pedals(_ value: Double) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: .pedals)
    }

    /// One left share per planned segment (60 s each); the first 5 s of every segment coast at
    /// 0 W with a misleading 0 % left share, which must not count.
    private static func recording(_ shares: [Double?]) -> RideSamples {
        var samples = RideSamples()
        for (index, share) in shares.enumerated() {
            for offset in 0..<60 {
                let coasting = offset < 5
                samples.record(
                    second: index * 60 + offset, power: pedals(coasting ? 0 : 200), cadence: nil, heartRate: nil,
                    balanceLeft: coasting ? 0 : share
                )
            }
        }
        return samples
    }

    private func result(seconds: Int = 240) -> RideResult {
        RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(TimeInterval(seconds)),
            durationSeconds: TimeInterval(seconds), avgPower: 200, avgHeartRate: nil,
            segments: Self.planned.enumerated().map {
                RideResult.Segment(index: $0, seconds: $1.seconds, skipped: false)
            }
        )
    }

    @Test("Fusion: only the pedals' balance counts, while they deliver the power, until it goes stale")
    func sr_5879daf5_ak_ts1c_fusion() {
        let pedals = UUID()
        let kickr = UUID()
        var fusion = RideSensorFusion()
        fusion.ingest(.power(.init(watts: 200, balanceLeft: 47)), from: kickr, role: .trainer, at: 0)
        #expect(fusion.balanceLeft(at: 0.5) == nil)
        fusion.ingest(.power(.init(watts: 210, balanceLeft: 49.5)), from: pedals, role: .powerMeter, at: 1)
        #expect(fusion.balanceLeft(at: 1.5) == 49.5)
        #expect(fusion.balanceLeft(at: 1 + RideLiveReadings.staleAfter + 0.1) == nil)
        fusion.drop(pedals, role: .powerMeter)
        #expect(fusion.balanceLeft(at: 1.5) == nil)
    }

    @Test("Recorder and file: the balance per second survives version 4; version 3 reads without one")
    func sr_5879daf5_ak_ts1c_recordingAndFile() throws {
        var recorder = RideRecorder(dayID: UUID())
        for second in 0..<3 {
            recorder.advance(to: Double(second) + 0.5, balanceLeft: 48.7) { _ in Self.pedals(200) }
        }
        #expect(recorder.samples.balance == [487, 487, 487])

        let samples = recorder.samples
        let data = samples.encoded()
        #expect(data.first == 4)
        #expect(try #require(RideSamples(data: data)) == samples)
        #expect(samples.prefix(2).balance == [487, 487])

        // Version 3 is version 4 without the balance series.
        var old = Data(data.prefix(data.count - samples.count * 2))
        old[0] = 3
        let legacy = try #require(RideSamples(data: old))
        #expect(legacy.power == samples.power)
        #expect(legacy.balance == [nil, nil, nil])
        #expect(RideBalance.leftShare(legacy) == nil)
    }

    @Test("Shares count pedaling seconds only; the trace holds 10-second means")
    func sr_5879daf5_ak_zpy8_shares() throws {
        let samples = Self.recording([50, 49, 50, 47])
        #expect(try #require(RideBalance.leftShare(samples)) == 49)
        #expect(RideBalance.leftShare(samples, in: 60..<120) == 49)
        #expect(RideBalance.leftShare(samples, in: 500..<600) == nil)
        let trace = RideBalance.trace(samples)
        #expect(trace.count == 24)
        #expect(trace[1] == 50)
        #expect(trace[23] == 47)
        #expect(RideBalance.leftShare(Self.recording([nil, nil, nil, nil])) == nil)
    }

    @Test("Note: balanced, balanced but for the worst interval, or leaning to one side")
    func sr_5879daf5_ak_zpy8_note() {
        #expect(RideBalance.note(left: 49.4, intervalShares: [49, 50.2]) == .even)
        #expect(RideBalance.note(left: 49.4, intervalShares: [53, nil, 46.5]) == .evenExcept(interval: 3, left: 46.5))
        #expect(RideBalance.note(left: 53.2, intervalShares: [53]) == .uneven(left: 53.2))
        #expect(RideBalance.isBalanced(48))
        #expect(!RideBalance.isBalanced(47.9))
    }

    @Test("Summary: the ride's and each interval's share, the trace and the note")
    func sr_5879daf5_ak_zpy8_summary() throws {
        let samples = Self.recording([50, 49, 50, 47])
        let summary = RideAnalysis.summarize(result: result(), planned: Self.planned, samples: samples, profile: nil)
        #expect(summary.balanceLeft == 49)
        #expect(summary.intervals.map(\.balanceLeft) == [49, 47])
        #expect(summary.balanceTrace.count == 24)
        #expect(summary.balanceNote == .evenExcept(interval: 2, left: 47))

        let none = RideAnalysis.summarize(
            result: result(), planned: Self.planned, samples: Self.recording([nil, nil, nil, nil]), profile: nil
        )
        #expect(none.balanceLeft == nil)
        #expect(none.balanceTrace.isEmpty)
        #expect(none.balanceNote == nil)
        #expect(none.intervals.allSatisfy { $0.balanceLeft == nil })
    }

    @Test("FIT: records carry the right share with the right-pedal bit; laps and session their mean")
    func sr_5879daf5_ak_qt5f_fit() throws {
        let workout = try #require(RideFitBuilder.workout(
            result: result(), samples: Self.recording([50, 49, 50, 47])
        ))
        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        let records = file.messages(20)
        // Coasting seconds carry no balance; 49 % left = 51 % right | 0x80.
        #expect(records[0].fields[30] == nil)
        #expect(records[65].fields[30] == UInt64(51 | 0x80))
        // Lap 4: 47 % left → 53.00 % right | 0x8000.
        #expect(file.messages(19).map { $0.fields[34] } == [5_000, 5_100, 5_000, 5_300].map { Optional(UInt64($0 | 0x8000)) })
        #expect(file.messages(18).first?.fields[37] == UInt64(5_100 | 0x8000))
    }

    @Test("FIT: a ride without balance leaves the fields out")
    func sr_5879daf5_ak_qt5f_fitWithoutBalance() throws {
        let workout = try #require(RideFitBuilder.workout(
            result: result(), samples: Self.recording([nil, nil, nil, nil])
        ))
        let file = try FitTestDecoder.decode(FitEncoder.encode(workout, timeZone: .gmt))
        #expect(file.messages(20).allSatisfy { $0.fields[30] == nil })
        #expect(file.messages(19).allSatisfy { $0.fields[34] == nil })
        #expect(file.messages(18).first?.fields[37] == nil)
    }

    @Test("Export: the ride's and each segment's left share, absent without data")
    func sr_5879daf5_ak_qt5f_export() {
        let exported = InterchangeRidePlan.result(from: result(), samples: Self.recording([50, 49, 50, 47]))
        #expect(exported.balanceLeft == 49)
        #expect(exported.segments.map(\.balanceLeft) == [50, 49, 50, 47])
        let without = InterchangeRidePlan.result(from: result(), samples: Self.recording([nil, nil, nil, nil]))
        #expect(without.balanceLeft == nil)
        #expect(without.segments.allSatisfy { $0.balanceLeft == nil })
    }
}
