import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// The sensor half of a ride (issue #449): the Bluetooth measurement parsers, cadence from crank
/// revolutions, the source choice per metric, the 1 Hz recording and its key figures, and the
/// recording's way into the result, the store and the export.
@Suite("RideSensors")
@MainActor
struct RideSensorTests {

    // MARK: - Parsers

    @Test("Heart rate: UInt8 and UInt16 formats, skin contact")
    func sr_c564f00b_ak_cf3b_heartRate() {
        #expect(HeartRateMeasurement.parse(Data([0x00, 0x48])) == .init(beatsPerMinute: 72))
        #expect(HeartRateMeasurement.parse(Data([0x01, 0x8C, 0x00])) == .init(beatsPerMinute: 140))
        #expect(HeartRateMeasurement.parse(Data([0x04, 0x48]))?.hasContact == false)
        #expect(HeartRateMeasurement.parse(Data([0x06, 0x48]))?.hasContact == true)
        #expect(HeartRateMeasurement.parse(Data([0x01, 0x8C])) == nil)
        #expect(HeartRateMeasurement.parse(Data()) == nil)
    }

    @Test("Cycling power: watts, crank data behind the optional fields, no negative power")
    func sr_c564f00b_ak_cf3b_cyclingPower() {
        let crankOnly = Data([0x20, 0x00, 0xFA, 0x00, 0x0A, 0x00, 0x00, 0x04])
        #expect(CyclingPowerMeasurement.parse(crankOnly) == .init(
            watts: 250, crank: .init(cumulative: 10, lastEventTime: 1_024)
        ))
        // Pedal power balance (bit 0) comes before the crank data.
        let withBalance = Data([0x21, 0x00, 0xFA, 0x00, 0x64, 0x0A, 0x00, 0x00, 0x04])
        #expect(CyclingPowerMeasurement.parse(withBalance)?.crank?.cumulative == 10)
        // Issue #495: 0x64 = 100 half-percent steps = 50 % on the reference pedal.
        #expect(CyclingPowerMeasurement.parse(withBalance)?.balanceLeft == 50)
        // Flags 0x0003: balance with the left pedal as reference; 0x61 = 97 → 48.5 % left.
        let leftReference = Data([0x03, 0x00, 0xFA, 0x00, 0x61])
        #expect(CyclingPowerMeasurement.parse(leftReference) == .init(watts: 250, balanceLeft: 48.5))
        // Raw values above 100 % are dropped; a cut-off balance reads as power only.
        #expect(CyclingPowerMeasurement.parse(Data([0x01, 0x00, 0xFA, 0x00, 0xC8]))?.balanceLeft == 100)
        #expect(CyclingPowerMeasurement.parse(Data([0x01, 0x00, 0xFA, 0x00, 0xFF])) == .init(watts: 250))
        #expect(CyclingPowerMeasurement.parse(Data([0x01, 0x00, 0xFA, 0x00])) == .init(watts: 250))
        #expect(CyclingPowerMeasurement.parse(crankOnly)?.balanceLeft == nil)
        #expect(CyclingPowerMeasurement.parse(Data([0x00, 0x00, 0xF6, 0xFF])) == .init(watts: 0))
        // Announced crank data that is cut off reads as power only.
        #expect(CyclingPowerMeasurement.parse(Data([0x20, 0x00, 0xFA, 0x00, 0x0A])) == .init(watts: 250))
        #expect(CyclingPowerMeasurement.parse(Data([0x00, 0x00, 0xFA])) == nil)
    }

    @Test("Indoor bike data: speed present when bit 0 is clear, cadence in half rpm, power, heart rate")
    func sr_c564f00b_ak_cf3b_indoorBikeData() {
        // Flags 0x0044: cadence + power; speed 36 km/h, cadence 90 rpm, 200 W.
        let kickr = Data([0x44, 0x00, 0x10, 0x0E, 0xB4, 0x00, 0xC8, 0x00])
        #expect(IndoorBikeData.parse(kickr) == .init(speedKmh: 36, watts: 200, cadence: 90))
        // Flags 0x0245: no speed (bit 0 set), cadence, power, heart rate.
        let noSpeed = Data([0x45, 0x02, 0xB4, 0x00, 0xC8, 0x00, 0x8C])
        #expect(IndoorBikeData.parse(noSpeed) == .init(watts: 200, cadence: 90, heartRate: 140))
        // Total distance (bit 4, UInt24) and resistance (bit 5) are skipped correctly.
        let distance = Data([0x74, 0x00, 0x10, 0x0E, 0xB4, 0x00, 0x01, 0x02, 0x03, 0x0A, 0x00, 0xC8, 0x00])
        #expect(IndoorBikeData.parse(distance) == .init(speedKmh: 36, watts: 200, cadence: 90))
        #expect(IndoorBikeData.parse(Data([0x44])) == nil)
    }

    @Test("Cadence from crank revolutions: rpm, held between events, 0 after 3 s, wraparound")
    func sr_c564f00b_ak_yzh8_crankCadence() throws {
        var calculator = CrankCadenceCalculator()
        #expect(calculator.update(.init(cumulative: 10, lastEventTime: 0), at: 0) == nil)
        // Mutating calls stay outside the macros: `#require` would call them on an immutable copy.
        let first = calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 0.7)
        let rpm = try #require(first)
        #expect(abs(rpm - 89.96) < 0.1)
        // The same event again keeps the cadence …
        #expect(calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 1.5) == rpm)
        // … until readings without a new event have come for 3 seconds.
        #expect(calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 2.5) == rpm)
        #expect(calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 3.5) == rpm)
        #expect(calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 4.5) == 0)

        var wrapping = CrankCadenceCalculator()
        _ = wrapping.update(.init(cumulative: 65_535, lastEventTime: 65_000), at: 0)
        let afterWrap = wrapping.update(.init(cumulative: 1, lastEventTime: 147), at: 0.7)
        let wrapped = try #require(afterWrap)
        #expect(abs(wrapped - 179.9) < 0.2)
    }

    @Test("A pause in delivery is no stop, and a pair across a wrapped event time gives no cadence")
    func sr_c564f00b_ak_x54g_cadenceAcrossDeliveryPauses() throws {
        // Issue #1056: about 90 rpm, a reading every 0.5 s, the same event again in between.
        var calculator = CrankCadenceCalculator()
        _ = calculator.update(.init(cumulative: 10, lastEventTime: 0), at: 0)
        let first = calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 0.5)
        let rpm = try #require(first)
        #expect(calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 1.0) == rpm)
        // The app was busy for 5 s; the queued readings come at once, a repeat first.
        #expect(calculator.update(.init(cumulative: 11, lastEventTime: 683), at: 6.0) == rpm)
        let bunchedReading = calculator.update(.init(cumulative: 12, lastEventTime: 1_366), at: 6.0)
        let bunched = try #require(bunchedReading)
        #expect(abs(bunched - 89.96) < 0.1)
        // A single reading after the pause with no new event keeps the cadence too.
        #expect(calculator.update(.init(cumulative: 12, lastEventTime: 1_366), at: 11.0) == bunched)
        // Repeats that keep coming still end in a stop.
        let stopped = [12.0, 13.0].map { time in
            calculator.update(.init(cumulative: 12, lastEventTime: 1_366), at: time)
        }
        #expect(stopped == [bunched, 0])

        // 100 s away: 149 revolutions, but the event time wrapped and shows only 36 s, which would
        // read as 244 rpm. The pair gives nothing; the next one does.
        var away = CrankCadenceCalculator()
        _ = away.update(.init(cumulative: 0, lastEventTime: 0), at: 0)
        let before = away.update(.init(cumulative: 1, lastEventTime: 683), at: 0.7)
        let held = try #require(before)
        let afterPause = away.update(.init(cumulative: 150, lastEventTime: 37_543), at: 100.7)
        #expect(afterPause == held)
        let nextReading = away.update(.init(cumulative: 151, lastEventTime: 38_226), at: 101.4)
        let next = try #require(nextReading)
        #expect(abs(next - 89.96) < 0.1)
    }

    // MARK: - Live values

    @Test("Pedals before the trainer, the strap for heart rate, stale values fall back")
    func sr_c564f00b_ak_qrk6_sourcePreference() {
        var readings = RideLiveReadings()
        readings.record(250, metric: .power, source: .pedals, at: 0)
        readings.record(240, metric: .power, source: .trainer, at: 0)
        readings.record(141, metric: .heartRate, source: .strap, at: 0)
        #expect(readings.current(.power, at: 1) == .init(value: 250, source: .pedals))
        #expect(readings.current(.heartRate, at: 1)?.source == .strap)
        #expect(readings.current(.cadence, at: 1) == nil)

        readings.record(238, metric: .power, source: .trainer, at: 3.5)
        #expect(readings.current(.power, at: 4) == .init(value: 238, source: .trainer))
        #expect(readings.current(.heartRate, at: 4) == nil)

        readings.record(255, metric: .power, source: .pedals, at: 4)
        readings.clear(.pedals)
        #expect(readings.current(.power, at: 4)?.source == .trainer)
    }

    @Test("A value no rider or heart reaches is dropped, so the last real one stays")
    func sr_c564f00b_ak_rkv9_implausibleDropped() {
        var fusion = RideSensorFusion()
        let pedals = UUID()
        let strap = UUID()
        fusion.ingest(.power(.init(watts: 280)), from: pedals, role: .powerMeter, at: 0)
        fusion.ingest(.power(.init(watts: 32_767)), from: pedals, role: .powerMeter, at: 0.5)
        #expect(fusion.current(.power, at: 1)?.value == 280)
        fusion.ingest(.power(.init(watts: 3_000)), from: pedals, role: .powerMeter, at: 1)
        #expect(fusion.current(.power, at: 1.5)?.value == 3_000)

        fusion.ingest(.heartRate(.init(beatsPerMinute: 150)), from: strap, role: .heartRate, at: 0)
        fusion.ingest(.heartRate(.init(beatsPerMinute: 65_535)), from: strap, role: .heartRate, at: 0.5)
        #expect(fusion.current(.heartRate, at: 1)?.value == 150)

        var bike = IndoorBikeData()
        bike.cadence = 400
        bike.watts = 5_000
        fusion.ingest(.bike(bike), from: UUID(), role: .trainer, at: 2)
        #expect(fusion.current(.cadence, at: 2.5) == nil)
        #expect(fusion.current(.power, at: 2.5)?.source == .pedals)
    }

    // MARK: - Recording

    private static func value(_ value: Double, _ source: RideSensorSource = .pedals) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: source)
    }

    @Test("Recording: gaps, re-recorded seconds, source counts, binary round trip")
    func sr_3074cc48_ak_zy0n_recording() throws {
        var samples = RideSamples()
        #expect(!samples.hasValues)
        samples.record(second: 0, power: Self.value(200), cadence: Self.value(90), heartRate: nil)
        samples.record(second: 1, power: Self.value(210, .trainer), cadence: nil, heartRate: Self.value(140, .strap))
        samples.record(second: 3, power: Self.value(220), cadence: Self.value(91.6), heartRate: Self.value(141, .strap))
        samples.record(second: 3, power: Self.value(221), cadence: Self.value(92), heartRate: Self.value(141, .strap))
        #expect(samples.count == 4)
        #expect(samples.power == [200, 210, nil, 221])
        #expect(samples.cadence == [90, nil, nil, 92])
        #expect(samples.heartRate == [nil, 140, nil, 141])
        #expect(samples.powerFromPedals == 2)
        #expect(samples.powerFromTrainer == 1)
        #expect(samples.powerSource == .pedals)
        #expect(samples.cadenceSource == .pedals)
        #expect(samples.hasValues)

        let decoded = try #require(RideSamples(data: samples.encoded()))
        #expect(decoded == samples)
        #expect(RideSamples(data: samples.encoded().prefix(30)) == nil)
        #expect(RideSamples(data: Data([9])) == nil)
        #expect(samples.prefix(2).power == [200, 210])
        #expect(samples.prefix(10) == samples)
    }

    // MARK: - Key figures

    private static func samples(power: [Int?], cadence: [Int?] = [], heartRate: [Int?] = []) -> RideSamples {
        var samples = RideSamples()
        for second in 0..<power.count {
            samples.record(
                second: second,
                power: power[second].map { Self.value(Double($0)) },
                cadence: cadence.indices.contains(second) ? cadence[second].map { Self.value(Double($0)) } : nil,
                heartRate: heartRate.indices.contains(second)
                    ? heartRate[second].map { Self.value(Double($0), .strap) } : nil
            )
        }
        return samples
    }

    @Test("Totals: averages, normalized power, max, work")
    func sr_3074cc48_ak_q7jf_totals() throws {
        let steady = RideMetrics.totals(Self.samples(
            power: Array(repeating: 200, count: 60),
            cadence: Array(repeating: 90, count: 50) + Array(repeating: 0, count: 10),
            heartRate: Array(repeating: 140, count: 59) + [150]
        ))
        #expect(steady.avgPower == 200)
        let steadyNP = try #require(steady.normalizedPower)
        #expect(abs(steadyNP - 200) < 0.001)
        #expect(steady.maxPower == 200)
        #expect(steady.kilojoules == 12)
        #expect(steady.avgCadence == 90)
        #expect(steady.maxHeartRate == 150)

        let surges = RideMetrics.totals(Self.samples(
            power: Array(repeating: 100, count: 60) + Array(repeating: 300, count: 60)
        ))
        #expect(surges.avgPower == 200)
        let surgesNP = try #require(surges.normalizedPower)
        #expect(surgesNP > 200)
        #expect(RideMetrics.normalizedPower(Array(repeating: 200, count: 29)) == nil)
        #expect(RideMetrics.totals(RideSamples()) == RideMetrics.Totals())
    }

    @Test("Segments: averages and time in target over each ridden span")
    func sr_3074cc48_ak_q7jf_segmentFigures() throws {
        let planned = [
            RideSegment(name: "Tempo", seconds: 60, mode: .free, power: .init(190, 210)),
            RideSegment(name: "Easy", seconds: 60, mode: .free)
        ]
        let samples = Self.samples(power: Array(repeating: 200, count: 45) + Array(repeating: 250, count: 45))
        let spans = RideMetrics.spans(planned: planned.map(\.seconds), skips: [], endedAt: 90)
        #expect(spans == [.init(index: 0, start: 0, end: 60), .init(index: 1, start: 60, end: 90)])
        let figures = RideMetrics.segments(samples, spans: spans, planned: planned)
        #expect(figures[0].avgPower == 212.5)
        // Issue #1059: seconds 5…59 count with their 3-second mean. Seconds 5…44 are in; second
        // 45's mean (216.7 W) lies 6.7 W above the band, which costs a third of its credit with
        // the 20 W fade; from second 46 the mean is 23.3 W or more above: no credit. 40⅔ of 55.
        let share = try #require(figures[0].timeInTarget?.power)
        #expect(abs(share - Self.tempoShare) < 1e-9)
        #expect(figures[1].avgPower == 250)
        #expect(figures[1].timeInTarget == nil)
    }

    /// The tempo segment's time in target in the recordings below: 45 s at 200 W, then 250 W,
    /// against 190–210 W (issues #847, #1059).
    private static let tempoShare = (40.0 + 2.0 / 3.0) / 55.0

    @Test("Time in target: a one-value power target counts with the screen's ±5 % band")
    func sr_3074cc48_ak_jywq_pointTargetBand() throws {
        // A 30-second interval planned as exactly 250 W, ridden between 240 and 260 W: the
        // screen showed it on target (237.5–262.5 W) all the way, so it counts in full, where
        // the exact value alone held almost no second.
        let planned = [RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(250, 250))]
        let power = (0..<30).map { $0.isMultiple(of: 2) ? 240 : 260 }
        let spans = [RideMetrics.Span(index: 0, start: 0, end: 30)]
        let figures = RideMetrics.segments(Self.samples(power: power), spans: spans, planned: planned)
        #expect(figures[0].timeInTarget?.power == 1)

        // A planned range stays as planned: 245 W is inside 250 W ±5 %, but 5 W below 250–260 W,
        // which costs 5 of the 25.5 W fade (10 % of the range's 255 W midpoint).
        let ranged = [RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(250, 260))]
        let steady = Array(repeating: 245, count: 30)
        let below = RideMetrics.segments(Self.samples(power: steady), spans: spans, planned: ranged)
        let belowShare = try #require(below[0].timeInTarget?.power)
        #expect(abs(belowShare - (1 - 5 / 25.5)) < 1e-9)
        let atPoint = RideMetrics.segments(Self.samples(power: steady), spans: spans, planned: planned)
        #expect(atPoint[0].timeInTarget?.power == 1)
    }

    @Test("Time in target: a power second outside the band counts less the farther it lies")
    func sr_3074cc48_ak_jywq_partialCredit() throws {
        // 250 W planned as one value: the band is 237.5–262.5 W, the credit is gone 25 W beyond it.
        let planned = [RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(250, 250))]
        let spans = [RideMetrics.Span(index: 0, start: 0, end: 30)]
        func share(_ watts: Int) throws -> Double {
            let figures = RideMetrics.segments(
                Self.samples(power: Array(repeating: watts, count: 30)), spans: spans, planned: planned
            )
            return try #require(figures[0].timeInTarget?.power)
        }
        // 8 % low all the way (230 W): 7.5 W beyond the band, 70 % credit; not green.
        let low = try share(230)
        #expect(abs(low - 0.7) < 1e-9)
        #expect(low < RideAnalysis.inTargetShare)
        // Just outside (236 W, 1.5 W beyond): 94 %, still green.
        let close = try share(236)
        #expect(abs(close - 0.94) < 1e-9)
        #expect(close >= RideAnalysis.inTargetShare)
        // 25 W beyond the band or more counts nothing, above as below.
        let high = try share(290)
        let far = try share(200)
        #expect(high == 0)
        #expect(far == 0)

        // A small target: at least ±5 W band and 10 W fade. 60 W planned, 50 W ridden: 5 W beyond.
        let easy = [RideSegment(name: "Spin", seconds: 30, mode: .free, power: .init(60, 60))]
        let figures = RideMetrics.segments(
            Self.samples(power: Array(repeating: 50, count: 30)), spans: spans, planned: easy
        )
        #expect(figures[0].timeInTarget?.power == 0.5)
    }

    @Test("Time in target: swinging around the target shows although the mean is on it")
    func sr_3074cc48_ak_g06p_swingAroundTarget() throws {
        // 3 seconds of ramp, then 2 seconds at 325 W and 2 at 175 W in turn against 250 W.
        let planned = [RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(250, 250))]
        let swing = [150, 180, 210] + (0..<27).map { ($0 / 2).isMultiple(of: 2) ? 325 : 175 }
        let spans = [RideMetrics.Span(index: 0, start: 0, end: 30)]
        let figures = RideMetrics.segments(Self.samples(power: swing), spans: spans, planned: planned)
        let share = try #require(figures[0].timeInTarget?.power)
        let judged = swing.dropFirst(5).map { Double($0) }
        let mean = judged.reduce(0, +) / Double(judged.count)
        #expect(TargetCorridor.Range(250, 250).displayed(for: .power).contains(mean))
        #expect(share < RideAnalysis.inTargetShare)
        #expect(abs(share - 0.46) < 1e-9)

        // The same swing by 15 % (288 / 212 W) is close enough to count as ridden cleanly.
        let mild = [150, 180, 210] + (0..<27).map { ($0 / 2).isMultiple(of: 2) ? 288 : 212 }
        let mildFigures = RideMetrics.segments(Self.samples(power: mild), spans: spans, planned: planned)
        let mildShare = try #require(mildFigures[0].timeInTarget?.power)
        #expect(mildShare >= RideAnalysis.inTargetShare)
    }

    @Test("Time in target: the first seconds are left out, the rest count with a short mean")
    func sr_3074cc48_ak_xqz1_meanAndSettling() throws {
        // The legs need 4 seconds to get from 150 W to the 250 W target; after that the power
        // jitters ±20 W around it. Every second after the settling counts as in target.
        let planned = [RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(250, 250))]
        let jitter = [230, 270, 245, 255, 235, 265]
        let power = [150, 180, 210, 240] + (0..<26).map { jitter[$0 % jitter.count] }
        let spans = [RideMetrics.Span(index: 0, start: 0, end: 30)]
        let figures = RideMetrics.segments(Self.samples(power: power), spans: spans, planned: planned)
        let share = try #require(figures[0].timeInTarget?.power)
        // Issue #1059: the mean never reaches back into the ramp. Second 5 counts alone with
        // 270 W, 7.5 W above the band (70 % credit); from second 6 every 3-second mean of the
        // jitter is inside. 24.7 of 25.
        #expect(abs(share - 24.7 / 25.0) < 1e-9)

        // Cadence settles over 3 seconds and counts with a 3-second mean.
        let cadencePlan = [RideSegment(name: "Spin", seconds: 10, mode: .free, cadence: .init(95, 105))]
        let cadence = [70, 85, 98, 104, 96, 102, 98, 100, 101, 99]
        let cadenceFigures = RideMetrics.segments(
            Self.samples(power: Array(repeating: 150, count: 10), cadence: cadence),
            spans: [RideMetrics.Span(index: 0, start: 0, end: 10)], planned: cadencePlan
        )
        #expect(cadenceFigures[0].timeInTarget?.cadence == 1)

        // A sensor dropout: the mean never reaches across it, and the seconds without a value
        // don't count. 200 W for 15 s, nothing for 5 s, then 300 W against a 300 W target: the
        // 200 W seconds are out, the 300 W ones in, none mixes the two.
        let gapPlan = [RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(300, 300))]
        let gapped: [Int?] = Array(repeating: 200, count: 15) + Array(repeating: nil, count: 5)
            + Array(repeating: 300, count: 10)
        let gapFigures = RideMetrics.segments(
            Self.samples(power: gapped), spans: [RideMetrics.Span(index: 0, start: 0, end: 30)], planned: gapPlan
        )
        #expect(gapFigures[0].timeInTarget?.power == 0.5)

        // A segment no longer than the window counts its mean once.
        let short = [RideSegment(name: "Kick", seconds: 4, mode: .free, power: .init(400, 400))]
        let kick = RideMetrics.segments(
            Self.samples(power: [380, 390, 410, 420]),
            spans: [RideMetrics.Span(index: 0, start: 0, end: 4)], planned: short
        )
        #expect(kick[0].timeInTarget?.power == 1)
    }

    @Test("Earlier rides get their time in target worked out again, once and nothing else")
    func sr_3074cc48_ak_h8vb_reworkEarlierRides() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let planned = [
            RideSegment(name: "On 1", seconds: 30, mode: .free, power: .init(250, 250)),
            RideSegment(name: "Off 1", seconds: 15, mode: .free, power: .init(95, 105))
        ]
        let power = (0..<30).map { $0.isMultiple(of: 2) ? 245 : 255 } + Array(repeating: 100, count: 15)
        let samples = Self.samples(power: power, heartRate: Array(repeating: 150, count: 45))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // As stored before issue #847: the exact 250 W held no second.
        var stale = RideDayActions.result(
            planned: planned, origin: .live(skips: [], endedAt: 45, startedAt: start, samples: samples),
            entry: .init(durationSeconds: 45, rpe: 9), now: start.addingTimeInterval(45)
        )
        stale.segments[0].timeInTarget = .init(power: 0)
        stale.note = "Hard"
        let recorded = TrainingDay()
        recorded.sessionType = .cycling
        recorded.rideSegments = planned
        context.insert(recorded)
        recorded.rideResult = stale
        recorded.rideSamples = samples

        // A ride logged by hand has no recording and stays as it is.
        let logged = TrainingDay()
        logged.sessionType = .cycling
        logged.rideSegments = planned
        context.insert(logged)
        var manual = RideResult(
            source: .manual, startedAt: start, finishedAt: start, durationSeconds: 45,
            segments: [.init(index: 0, seconds: 30, skipped: false, timeInTarget: .init(power: 0.2))]
        )
        manual.rpe = 6
        logged.rideResult = manual
        context.saveChanges()

        #expect(RideTimeInTargetRework.run(context: context))
        let reworked = try #require(recorded.rideResult)
        #expect(reworked.segments[0].timeInTarget?.power == 1)
        #expect(reworked.segments[1].timeInTarget == stale.segments[1].timeInTarget)
        var expected = stale
        expected.segments[0].timeInTarget = reworked.segments[0].timeInTarget
        #expect(reworked == expected)
        #expect(recorded.rideSamples == samples)
        #expect(logged.rideResult == manual)

        // Running it again changes nothing.
        let before = recorded.rideResultData
        #expect(RideTimeInTargetRework.run(context: context))
        #expect(recorded.rideResultData == before)
        var again = reworked
        let changedAgain = again.reworkTimeInTarget(samples, planned: planned)
        #expect(!changedAgain)

        // After a skip the stored lengths are rounded: those segments keep their share.
        var skipped = stale
        skipped.segments[0].skipped = true
        skipped.segments[1].timeInTarget = .init(power: 0.3)
        skipped.reworkTimeInTarget(samples, planned: planned)
        #expect(skipped.segments[0].timeInTarget?.power == 1)
        #expect(skipped.segments[1].timeInTarget?.power == 0.3)
    }

    @Test("10-second means for the export")
    func sr_3074cc48_ak_q7jf_tenSecondMeans() {
        let series: [Int?] = Array(repeating: 100, count: 10) + Array(repeating: 200, count: 5)
            + Array(repeating: nil, count: 5) + Array(repeating: nil, count: 10) + [7]
        #expect(RideMetrics.tenSecondMeans(series) == [100, 200, nil, 7])
    }

    // MARK: - Result, store, export

    private static let plan = [
        RideSegment(name: "Tempo", seconds: 60, mode: .free, power: .init(190, 210)),
        RideSegment(name: "Easy", seconds: 60, mode: .free)
    ]

    @Test("A recorded live ride becomes a trainer result with the measured figures")
    func sr_3074cc48_ak_kn31_measuredResult() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let samples = Self.samples(
            power: Array(repeating: 200, count: 45) + Array(repeating: 250, count: 46),
            heartRate: Array(repeating: 140, count: 91)
        )
        let result = RideDayActions.result(
            planned: Self.plan,
            origin: .live(skips: [], endedAt: 90, startedAt: start, samples: samples),
            entry: .init(durationSeconds: 90, avgPower: 999, rpe: 7), now: start.addingTimeInterval(100)
        )
        #expect(result.source == .trainer)
        #expect(result.powerSource == .pedals)
        // The recording is cut at the ride's end (second 90 is not part of it).
        #expect(result.avgPower == 225)
        #expect(result.avgHeartRate == 140)
        #expect(result.rpe == 7)
        #expect(result.maxPower == 250)
        #expect(result.segments.map(\.avgPower) == [212.5, 250])
        #expect(result.segments[0].timeInTarget?.power == Self.tempoShare)

        // Without values it stays a manual log with what the rider typed.
        let manual = RideDayActions.result(
            planned: Self.plan, origin: .live(skips: [], endedAt: 90, startedAt: start),
            entry: .init(durationSeconds: 90, avgPower: 205), now: start
        )
        #expect(manual.source == .manual)
        #expect(manual.avgPower == 205)
        #expect(manual.normalizedPower == nil)
    }

    @Test("Finishing stores a live recording on the day; corrections keep it, a manual log drops it")
    func sr_3074cc48_ak_kn31_storedRecording() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = Self.plan
        context.insert(day)
        let samples = Self.samples(power: [200, 210, 220], heartRate: [140, 141, 142])
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let measured = RideDayActions.result(
            planned: Self.plan, origin: .live(skips: [], endedAt: 3, startedAt: start, samples: samples),
            entry: .init(durationSeconds: 3, rpe: 6), now: start
        )
        #expect(RideDayActions.finish(day, result: measured, recording: samples, context: context))
        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideSamples == samples)

        // Reopen, then "Log ride" with another duration: the recorded result keeps its
        // measurements and recording and only takes the new duration and RPE.
        RideDayActions.reopen(day, context: context)
        let corrected = RideDayActions.result(
            planned: Self.plan, origin: .logged(previous: day.rideResult),
            entry: .init(durationSeconds: 600, avgPower: 999, rpe: 8), now: start.addingTimeInterval(86_400)
        )
        #expect(corrected.source == .trainer)
        #expect(corrected.durationSeconds == 600)
        #expect(corrected.avgPower == 210)
        #expect(corrected.rpe == 8)
        #expect(corrected.startedAt == start)
        #expect(corrected.finishedAt == start.addingTimeInterval(600))
        #expect(corrected.segments == measured.segments)
        RideDayActions.finish(day, result: corrected, context: context)
        #expect(day.rideSamples == samples)
        #expect(RideMetrics.Totals(recorded: corrected)?.avgHeartRate == 141)

        // A live finish without devices replaces the earlier recording with none.
        RideDayActions.reopen(day, context: context)
        let manual = RideDayActions.result(
            planned: Self.plan, origin: .live(skips: [], endedAt: 60, startedAt: start),
            entry: .init(durationSeconds: 60), now: start
        )
        #expect(RideMetrics.Totals(recorded: manual) == nil)
        RideDayActions.finish(day, result: manual, recording: RideSamples(), context: context)
        #expect(day.rideSamplesData == nil)
    }

    @Test("A manual log over a day with a leftover recording drops it; a discard leaves it")
    func sr_3074cc48_ak_kn31_manualLogDropsRecording() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        context.insert(day)
        day.rideSamples = Self.samples(power: [200])
        day.startedAt = Date()
        RideDayActions.discardStart(day, context: context)
        #expect(day.startedAt == nil)
        #expect(day.rideSamples != nil)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let logged = RideDayActions.result(
            planned: [], origin: .logged(previous: nil), entry: .init(durationSeconds: 600), now: now
        )
        RideDayActions.finish(day, result: logged, context: context)
        #expect(day.rideSamplesData == nil)
    }

    @Test("The export carries the measured figures and the recording as 10-second means")
    func sr_3074cc48_ak_wg31_exportedRecording() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = Self.plan
        context.insert(day)
        let samples = Self.samples(power: Array(repeating: 200, count: 45) + Array(repeating: 250, count: 45))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let result = RideDayActions.result(
            planned: Self.plan, origin: .live(skips: [], endedAt: 90, startedAt: start, samples: samples),
            entry: .init(durationSeconds: 90), now: start
        )
        RideDayActions.finish(day, result: result, recording: samples, context: context)

        let exported = try #require(InterchangeRidePlan.plan(of: day)?.result)
        #expect(exported.source == .trainer)
        #expect(exported.powerSource == .pedals)
        #expect(exported.cadenceSource == nil)
        #expect(exported.avgPower == 225)
        #expect(exported.samples?.intervalSeconds == 10)
        #expect(exported.samples?.power == [200, 200, 200, 200, 225, 250, 250, 250, 250])
        #expect(exported.samples?.heartRate == [Int?](repeating: nil, count: 9))
        #expect(exported.segments[0].timeInTarget?.power == Self.tempoShare)
    }

    // MARK: - Fusion, recorder, file

    @Test("Fusion: role decides the source, crank data becomes cadence, no contact means no heart rate")
    func sr_c564f00b_ak_qrk6_fusion() {
        let pedals = UUID()
        let kickr = UUID()
        let strap = UUID()
        var fusion = RideSensorFusion()
        fusion.ingest(.power(.init(watts: 250, crank: .init(cumulative: 10, lastEventTime: 0))),
                      from: pedals, role: .powerMeter, at: 0)
        fusion.ingest(.power(.init(watts: 252, crank: .init(cumulative: 11, lastEventTime: 683))),
                      from: pedals, role: .powerMeter, at: 0.7)
        fusion.ingest(.bike(.init(watts: 240, cadence: 88, heartRate: 150)), from: kickr, role: .trainer, at: 0.7)
        fusion.ingest(.heartRate(.init(beatsPerMinute: 141, hasContact: false)), from: strap, role: .heartRate, at: 0.7)
        #expect(fusion.current(.power, at: 1) == .init(value: 252, source: .pedals))
        #expect(fusion.current(.cadence, at: 1)?.source == .pedals)
        // The strap has no contact, so the trainer's relayed heart rate is used.
        #expect(fusion.current(.heartRate, at: 1) == .init(value: 150, source: .trainer))
        fusion.ingest(.heartRate(.init(beatsPerMinute: 141)), from: strap, role: .heartRate, at: 0.8)
        #expect(fusion.current(.heartRate, at: 1)?.source == .strap)

        fusion.drop(pedals, role: .powerMeter)
        #expect(fusion.current(.power, at: 1) == .init(value: 240, source: .trainer))
        #expect(fusion.current(.cadence, at: 1) == .init(value: 88, source: .trainer))
    }

    @Test("Fusion: a heart rate of 0 counts as missing, from the strap and from the trainer (R-13)")
    func sr_c564f00b_ak_qrk6_fusionZeroHeartRate() {
        var fusion = RideSensorFusion()
        fusion.ingest(.heartRate(.init(beatsPerMinute: 0)), from: UUID(), role: .heartRate, at: 0)
        #expect(fusion.current(.heartRate, at: 0.5) == nil)
        fusion.ingest(.bike(.init(watts: 200, cadence: 90, heartRate: 0)), from: UUID(), role: .trainer, at: 0.6)
        #expect(fusion.current(.heartRate, at: 0.7) == nil)
    }

    @Test("Recorder: fills every second up to elapsed, gaps beyond 3 s back, nothing twice")
    func sr_3074cc48_ak_zy0n_recorder() {
        let values: (TargetCorridor.Metric) -> RideLiveReadings.Value? = { metric in
            metric == .power ? Self.value(200) : nil
        }
        var recorder = RideRecorder(dayID: UUID())
        recorder.advance(to: 0.4, values: values)
        recorder.advance(to: 0.9, values: values)
        #expect(recorder.samples.power == [200])
        // A late tick: seconds 1 and 2 are filled, not skipped.
        recorder.advance(to: 2.1, values: values)
        #expect(recorder.samples.power == [200, 200, 200])
        // Back after 10 s away: only the last 3 seconds get the current value.
        recorder.advance(to: 12.5, values: values)
        #expect(recorder.samples.count == 13)
        #expect(recorder.samples.power[3..<9].allSatisfy { $0 == nil })
        #expect(recorder.samples.power[9...].allSatisfy { $0 == 200 })
        #expect(recorder.samples.powerFromPedals == 7)

        let resumed = RideRecorder(dayID: recorder.dayID, resuming: recorder.samples)
        var next = resumed
        next.advance(to: 12.9, values: values)
        #expect(next.samples == recorder.samples)
        next.advance(to: -1, values: values)
        #expect(next.samples == recorder.samples)
    }

    @Test("Recording file: save, load, delete; a broken file reads as none")
    func sr_3074cc48_ak_qp69_recordingFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "RideRecordingTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RideRecordingStore(directory: directory)
        let dayID = UUID()
        #expect(store.load(dayID: dayID) == nil)
        let samples = Self.samples(power: [200, nil, 220])
        #expect(store.save(samples, dayID: dayID))
        #expect(store.load(dayID: dayID) == samples)
        #expect(store.load(dayID: UUID()) == nil)

        try Data([9, 9, 9]).write(to: directory.appending(path: "\(dayID.uuidString).ride"))
        #expect(store.load(dayID: dayID) == nil)
        store.delete(dayID: dayID)
        #expect(store.load(dayID: dayID) == nil)
    }

    // MARK: - Paired devices

    @Test("One device per role; pairing a device elsewhere moves it; JSON round trip")
    func sr_c564f00b_ak_zfjc_pairedSensors() {
        var paired = PairedSensors()
        let kickr = PairedSensors.Device(id: UUID(), name: "KICKR 1A2B")
        let pedals = PairedSensors.Device(id: UUID(), name: "ASSIOMA12345L")
        paired.pair(kickr, as: .trainer)
        paired.pair(pedals, as: .powerMeter)
        #expect(paired[.trainer] == kickr)
        #expect(paired.role(of: pedals.id) == .powerMeter)

        paired.pair(kickr, as: .powerMeter)
        #expect(paired[.trainer] == nil)
        #expect(paired[.powerMeter] == kickr)

        #expect(PairedSensors.decode(paired.encoded()) == paired)
        #expect(PairedSensors.decode("") == PairedSensors())
        #expect(PairedSensors.decode("{") == PairedSensors())
        paired.forget(.powerMeter)
        #expect(paired.isEmpty)
        #expect(PairedSensors.Role.heartRate.serviceUUID == "180D")
        #expect(PairedSensors.Role.powerMeter.source == .pedals)
    }
}
