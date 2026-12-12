import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #936: the heart-rate hold of a planned zone 2 segment: where it works, its prediction,
/// the slow steps down and up, its ceiling and floor, pauses and interruptions, a missing strap,
/// switching it off, what the day and the export keep, and a closed loop with a synthetic rider.
@Suite("HeartRateHold")
@MainActor
struct HeartRateHoldTests {

    /// FTP 200 W (ceiling 150 W), LTHR 163.
    nonisolated static let profile = PowerProfile(thresholdWatts: 200, maxHeartRate: 190, thresholdHeartRate: 163)
    /// 40 min holding 124–132 bpm from 125 W: floor −30 W (25 % = 31.25 W, rounded down to 5 W).
    nonisolated static let hold = RideSegment(
        name: "Endurance", seconds: 2_400, mode: .erg, power: .init(125, 125), ergWatts: 125,
        heartRate: .init(124, 132), heartRateHold: true
    )
    nonisolated static let warmUp = RideSegment(name: "Warm-up", seconds: 600, mode: .erg, ergWatts: 100)

    /// One second per entry, from second 0 of the hold segment.
    static func recording(power: [Int?], heartRate: [Double?]) -> RideSamples {
        var samples = RideSamples()
        for second in power.indices {
            samples.record(
                second: second, power: power[second].map { RideLiveReadings.Value(value: Double($0), source: .pedals) },
                cadence: nil, heartRate: heartRate[second].map { RideLiveReadings.Value(value: $0, source: .strap) }
            )
        }
        return samples
    }

    /// `seconds` at `watts` and `bpm`.
    static func steady(_ bpm: Double, watts: Int = 125, seconds: Int = 700) -> RideSamples {
        recording(power: Array(repeating: watts, count: seconds), heartRate: Array(repeating: bpm, count: seconds))
    }

    static func position(_ samples: RideSamples, planned: RideSegment = hold, index: Int = 0) -> HeartRateControl.Position {
        .init(planned: planned, index: index, mode: .erg, intoSegment: samples.count, second: samples.count)
    }

    static func action(
        _ samples: RideSamples, planned: RideSegment = hold, changes: [RideFormChange] = [],
        memory: HeartRateHold.Memory = .init(), profile: PowerProfile? = profile
    ) -> HeartRateHold.Action? {
        HeartRateHold.action(
            at: position(samples, planned: planned), samples: samples, profile: profile, changes: changes, memory: memory
        )
    }

    static func step(_ watts: Int, at second: Int, segment: Int = 0) -> RideFormChange {
        RideFormChange(segment: segment, second: second, percent: 0, watts: watts)
    }

    // MARK: - Where and when

    @Test("Works only in a marked ERG segment with a heart-rate target and an FTP, until switched off")
    func sr_5dba5bac_ak_jxx1_whereItWorks() {
        let memory = HeartRateHold.Memory()
        #expect(HeartRateHold.applies(to: Self.hold, mode: .erg, profile: Self.profile, memory: memory))
        #expect(!HeartRateHold.applies(to: Self.hold, mode: .free, profile: Self.profile, memory: memory))
        #expect(!HeartRateHold.applies(
            to: Self.hold, mode: .erg, profile: PowerProfile(thresholdHeartRate: 163), memory: memory
        ))
        #expect(!HeartRateHold.applies(to: Self.hold, mode: .erg, profile: nil, memory: memory))
        #expect(!HeartRateHold.applies(
            to: Self.hold, mode: .erg, profile: Self.profile, memory: HeartRateHold.Memory(isOff: true)
        ))
        var unmarked = Self.hold
        unmarked.heartRateHold = nil
        #expect(!HeartRateHold.applies(to: unmarked, mode: .erg, profile: Self.profile, memory: memory))
        var noTarget = Self.hold
        noTarget.heartRate = nil
        #expect(!noTarget.holdsHeartRate)
        #expect(!HeartRateHold.applies(to: noTarget, mode: .erg, profile: Self.profile, memory: memory))
        // Elsewhere nothing happens, however high the heart rate.
        #expect(Self.action(Self.steady(150), planned: unmarked) == nil)
    }

    @Test("The first 8 minutes ride the start target")
    func sr_5dba5bac_ak_fywr_settle() {
        #expect(Self.action(Self.steady(140, seconds: 479)) == nil)
        #expect(Self.action(Self.steady(140, seconds: 480)) == .lower)
        let settling = HeartRateHold.status(
            at: Self.position(Self.steady(140, seconds: 300)), samples: Self.steady(140, seconds: 300),
            profile: Self.profile, changes: [], memory: .init()
        )
        #expect(settling == .settling(fromMinute: 8))
    }

    // MARK: - Prediction

    @Test("The prediction adds what the measured power has yet to add, through a 66-second lag")
    func sr_5dba5bac_ak_wghp_prediction() throws {
        // Steady at the target: the prediction is the 60-second mean.
        let steady = Self.steady(128)
        let flat = HeartRateHold.Prediction(samples: steady, segmentStart: 0, upTo: 700, startWatts: 125, steps: [])
        #expect(try #require(flat.value(before: 700)) == 128)
        // A step 20 W down at second 600, ridden: the lag still remembers the higher power, so the
        // prediction lies below the mean by 0.35 × (target − lagged mean).
        let power = (0..<700).map { $0 < 600 ? 125 : 105 }
        let samples = Self.recording(power: power, heartRate: Array(repeating: 130, count: 700))
        let stepped = HeartRateHold.Prediction(
            samples: samples, segmentStart: 0, upTo: 700, startWatts: 125, steps: [Self.step(-20, at: 600)]
        )
        var lag = 125.0
        var lagged: [Double] = []
        for watts in power {
            lag += (Double(watts) - lag) / 66
            lagged.append(lag)
        }
        let meanLagged = lagged[640..<700].reduce(0, +) / 60
        let expected = 130 + 0.35 * (105 - meanLagged)
        #expect(abs(try #require(stepped.value(before: 700)) - expected) < 1e-9)
        #expect(expected < 130)
        // A second without power keeps the lag where it was; the measured power, never the target.
        var gappy = power.map(Optional.some)
        gappy[650] = nil
        let held = HeartRateHold.Prediction(
            samples: Self.recording(power: gappy, heartRate: Array(repeating: 130, count: 700)),
            segmentStart: 0, upTo: 700, startWatts: 125, steps: [Self.step(-20, at: 600)]
        )
        #expect(held.value(before: 700) == nil) // missing power is a pause for 60 s
        #expect(held.value(before: 711) == nil) // nothing recorded beyond the recording
        let later = Self.recording(
            power: gappy + Array(repeating: 105, count: 100), heartRate: Array(repeating: 130, count: 800)
        )
        let resumed = HeartRateHold.Prediction(
            samples: later, segmentStart: 0, upTo: 800, startWatts: 125, steps: [Self.step(-20, at: 600)]
        )
        var lagHeld = 125.0
        var laggedHeld: [Double] = []
        for watts in gappy + Array(repeating: 105, count: 100) {
            if let watts { lagHeld += (Double(watts) - lagHeld) / 66 }
            laggedHeld.append(lagHeld)
        }
        let expectedHeld = 130 + 0.35 * (105 - laggedHeld[740..<800].reduce(0, +) / 60)
        #expect(abs(try #require(resumed.value(before: 800)) - expectedHeld) < 1e-9)
        // The trainer holding more than it is asked counts as measured.
        let over = Self.recording(power: Array(repeating: 135, count: 700), heartRate: Array(repeating: 128, count: 700))
        let measured = HeartRateHold.Prediction(samples: over, segmentStart: 0, upTo: 700, startWatts: 125, steps: [])
        #expect(try #require(measured.value(before: 700)) < 128)
    }

    // MARK: - Steps

    @Test("Lower: predicted at or above the band for 60 s and 60 s since the last step")
    func sr_5dba5bac_ak_w9xg_lower() {
        #expect(Self.action(Self.steady(132)) == .lower)
        #expect(Self.action(Self.steady(131)) == nil)
        #expect(Self.action(Self.steady(140), memory: .init(lastStepSecond: 650)) == nil)
        #expect(Self.action(Self.steady(140), memory: .init(lastStepSecond: 640)) == .lower)
        // The last of the 60 seconds just below is not enough: (59 × 132 + 100) / 60 < 132.
        var heartRate = Array(repeating: Optional(132.0), count: 700)
        heartRate[699] = 100
        let dip = Self.recording(power: Array(repeating: 125, count: 700), heartRate: heartRate)
        #expect(Self.action(dip) == nil)
    }

    @Test("Raise: predicted at or below the band for 90 s, 90 s since the last step, up to 75 % FTP")
    func sr_5dba5bac_ak_z06t_raise() {
        #expect(Self.action(Self.steady(124)) == .raise)
        #expect(Self.action(Self.steady(125)) == nil)
        #expect(Self.action(Self.steady(118), memory: .init(lastStepSecond: 620)) == nil)
        #expect(Self.action(Self.steady(118), memory: .init(lastStepSecond: 610)) == .raise)
        // Above the plan is fine, up to 150 W (75 % of 200 W).
        #expect(HeartRateHold.ceilingWatts(of: Self.hold, profile: Self.profile) == 150)
        let at145 = Self.steady(118, watts: 145)
        #expect(Self.action(at145, changes: [Self.step(20, at: 10)]) == .raise)
        let at150 = Self.steady(118, watts: 150)
        #expect(Self.action(at150, changes: [Self.step(25, at: 10)]) == nil)
        // 75 % of 190 W = 142.5 W, rounded down to 140 W.
        #expect(HeartRateHold.ceilingWatts(of: Self.hold, profile: PowerProfile(thresholdWatts: 190)) == 140)
        // A start target above the ceiling is the ceiling.
        var high = Self.hold
        high.ergWatts = 160
        #expect(HeartRateHold.ceilingWatts(of: high, profile: Self.profile) == 160)
    }

    @Test("Floor: 25 % below the start target, then the athlete is told once")
    func sr_5dba5bac_ak_dbyz_floor() {
        #expect(HeartRateHold.floorWatts(of: Self.hold) == -30)
        let low = Self.steady(140, watts: 95)
        let atFloor = [Self.step(-30, at: 10)]
        #expect(Self.action(Self.steady(140, watts: 100), changes: [Self.step(-25, at: 10)]) == .lower)
        #expect(Self.action(low, changes: atFloor) == .floorReached)
        #expect(Self.action(low, changes: atFloor, memory: .init(floorNoticeShown: true)) == nil)
        let status = HeartRateHold.status(
            at: Self.position(low), samples: low, profile: Self.profile, changes: atFloor,
            memory: .init(floorNoticeShown: true)
        )
        #expect(status == .atFloor(target: 95))
    }

    @Test("A pedalling pause makes the predictions missing")
    func sr_5dba5bac_ak_gp8g_pause() {
        // Pedalling stopped at 660 for 20 s: no step until 60 s after it, though the heart rate is high.
        var power = Array(repeating: Optional(125), count: 800)
        for second in 660..<680 { power[second] = 0 }
        let paused = Self.recording(power: power, heartRate: Array(repeating: 140, count: 800))
        let upTo = { (second: Int) -> RideSamples in
            Self.recording(power: Array(power[0..<second]), heartRate: Array(repeating: 140, count: second))
        }
        #expect(Self.action(upTo(700)) == nil)
        #expect(Self.action(upTo(739)) == nil)
        #expect(Self.action(paused) == .lower)
        // Under half the target counts as a pause, above it doesn't.
        var soft = Array(repeating: Optional(125), count: 700)
        soft[680] = 62
        #expect(Self.action(Self.recording(power: soft, heartRate: Array(repeating: 140, count: 700))) == nil)
        soft[680] = 63
        #expect(Self.action(Self.recording(power: soft, heartRate: Array(repeating: 140, count: 700))) == .lower)
        let status = HeartRateHold.status(
            at: Self.position(upTo(700)), samples: upTo(700), profile: Self.profile, changes: [], memory: .init()
        )
        #expect(status == .waiting)
    }

    @Test("After an interruption of the checks no step follows for 60 s")
    func sr_5dba5bac_ak_pnfw_interruption() {
        let memory = HeartRateHold.Memory()
        #expect(memory.resuming(after: 1, at: 700) == memory)
        #expect(memory.resuming(after: 5, at: 700) == memory)
        let resumed = memory.resuming(after: 5.5, at: 700)
        #expect(resumed.quietUntilSecond == 760)
        #expect(memory.resuming(after: nil, at: 700).quietUntilSecond == 760)
        #expect(Self.action(Self.steady(140), memory: resumed) == nil)
        #expect(Self.action(Self.steady(140, seconds: 760), memory: resumed) == .lower)
        // A second interruption never shortens the quiet time.
        #expect(resumed.resuming(after: 10, at: 650).quietUntilSecond == 760)
    }

    @Test("Fewer than 45 heart-rate seconds in a window: nothing changes")
    func sr_5dba5bac_ak_g1x3_missingStrap() {
        var heartRate = Array(repeating: Optional(140.0), count: 700)
        for second in 650..<666 { heartRate[second] = nil }
        let gap = Self.recording(power: Array(repeating: 125, count: 700), heartRate: heartRate)
        #expect(Self.action(gap) == nil)
        for second in 650..<666 { heartRate[second] = second < 665 ? nil : 140 }
        let fewer = Self.recording(power: Array(repeating: 125, count: 700), heartRate: heartRate)
        #expect(Self.action(fewer) == .lower) // 45 of 60 is enough
    }

    @Test("Switched off: the segment keeps its last target and no step follows")
    func sr_5dba5bac_ak_sj93_switchOff() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(context)
        ride.rideFormChanges = [Self.step(-5, at: 600, segment: 1), Self.step(-5, at: 700, segment: 1)]
        let off = RideDayActions.switchHoldOff(memory: HeartRateHold.Memory(lastStepSecond: 700))
        #expect(off.isOff)
        #expect(ride.effectiveRideSegments[1].ergTarget == 115)
        #expect(Self.action(Self.steady(140), memory: off) == nil)
        #expect(HeartRateHold.status(
            at: Self.position(Self.steady(140)), samples: Self.steady(140), profile: Self.profile,
            changes: ride.rideFormChanges, memory: off
        ) == nil)
        // The ride state keeps it; an older state without it still decodes.
        let dayID = UUID()
        let raw = ActiveRideState(dayId: dayID, heartRateHold: off).encoded()
        #expect(ActiveRideState.heartRateHold(in: raw, forDayID: dayID) == off)
        #expect(ActiveRideState.heartRateHold(in: raw, forDayID: UUID()) == HeartRateHold.Memory())
        let legacy = #"{"dayId":"\#(dayID.uuidString)","skips":[]}"#
        #expect(ActiveRideState.heartRateHold(in: legacy, forDayID: dayID) == HeartRateHold.Memory())
    }

    @Test("No carry: a later segment starts at its plan, and the brake carries nothing from a hold")
    func sr_5dba5bac_ak_jknh_sr_c4443c8e_ak_dzxb_noCarry() {
        // A second hold segment ignores the first one's steps.
        let changes = [Self.step(-15, at: 900, segment: 0)]
        let second = Self.steady(128)
        #expect(HeartRateHold.prediction(
            at: Self.position(second, index: 1), samples: second, changes: changes
        )?.target(at: 600) == 125)
        let applied = RideFormChange.apply(changes, to: [Self.hold, Self.hold])
        #expect(applied[0].ergTarget == 110)
        #expect(applied[1].ergTarget == 125)
        // The brake never works in a hold segment, and carries nothing from one.
        let brakeProfile = PowerProfile(thresholdWatts: 200, maxHeartRate: 190, thresholdHeartRate: 160)
        #expect(!HeartRateBrake.applies(to: Self.hold, mode: .erg, profile: brakeProfile, memory: .init()))
        let endurance = RideSegment(name: "Endurance", seconds: 1_800, mode: .erg, ergWatts: 140)
        let brakeAt = HeartRateBrake.Position(planned: endurance, index: 1, mode: .erg, intoSegment: 10, second: 3_000)
        #expect(HeartRateBrake.action(
            at: brakeAt, samples: Self.steady(120), profile: brakeProfile, changes: changes, memory: .init()
        ) == .carry(watts: -15))
        #expect(HeartRateBrake.action(
            at: brakeAt, samples: Self.steady(120), profile: brakeProfile, changes: changes, memory: .init(),
            holdSegments: [0]
        ) == nil)
        #expect(HeartRateControl.holdSegments([Self.hold, endurance]) == [0])
        // Without a heart-rate target (no LTHR at the start) the segment is a plain ERG segment.
        var unheld = Self.hold
        unheld.heartRate = nil
        #expect(HeartRateBrake.applies(to: unheld, mode: .erg, profile: brakeProfile, memory: .init()))
    }

    // MARK: - Stored and exported

    @Test("The day keeps the steps, the result names start, last and steps, the export lists them")
    func sr_5dba5bac_ak_tq2h_storedAndExported() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(context)
        // 600 s warm-up, then the hold 700 s in: high.
        let samples = Self.recording(
            power: Array(repeating: 100, count: 600) + Array(repeating: 125, count: 700),
            heartRate: Array(repeating: 110, count: 600) + Array(repeating: 140, count: 700)
        )
        let position = HeartRateControl.Position(
            planned: Self.hold, index: 1, mode: .erg, intoSegment: 700, second: 1_300
        )
        let result = RideDayActions.checkHold(
            at: position, reading: .init(samples, Self.profile, gap: 1), on: ride, memory: .init(), context: context
        )
        #expect(result.changed)
        #expect(result.memory.lastStepSecond == 1_300)
        #expect(ride.rideFormChanges == [Self.step(-5, at: 1_300, segment: 1)])
        #expect(ride.effectiveRideSegments[1].ergTarget == 120)
        #expect(ride.rideSegmentsBeforeBrake[1].ergTarget == 125)
        let again = RideDayActions.checkHold(
            at: position, reading: .init(samples, Self.profile, gap: 1), on: ride, memory: result.memory, context: context
        )
        #expect(!again.changed)
        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideFormChanges.first?.watts == -5)
        #expect(fetched.rideSegments[1].heartRateHold == true)

        // The result: start, last and steps per hold segment; the brake's lines leave it out.
        let changes = [
            Self.step(-5, at: 1_300, segment: 1), Self.step(-5, at: 1_400, segment: 1), Self.step(5, at: 1_600, segment: 1)
        ]
        let planned = [Self.warmUp, Self.hold]
        #expect(HeartRateHold.summaries(changes, planned: planned) == [
            .init(segment: 1, startWatts: 125, lastWatts: 120, steps: 3)
        ])
        #expect(HeartRateBrake.summaries(changes, holdSegments: HeartRateControl.holdSegments(planned)).isEmpty)

        RideDayActions.discardStart(ride, context: context)
        #expect(ride.rideFormChanges.isEmpty)

        // Export: the segment carries its mark, the steps are listed in watts.
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = planned
        day.rideTemplateId = "custom-z2"
        day.rideFormChanges = changes
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        day.rideResult = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(3_000), durationSeconds: 3_000,
            avgPower: 120, avgHeartRate: 128, segments: [
                RideResult.Segment(index: 0, seconds: 600, skipped: false),
                RideResult.Segment(index: 1, seconds: 2_400, skipped: false)
            ]
        )
        day.status = .completed
        let session = try #require(InterchangeRidePlan.plan(of: day))
        #expect(session.segments[1].heartRateHold == true)
        #expect(session.segments[0].heartRateHold == nil)
        #expect(session.result?.formChanges?.map(\.watts) == [-5, -5, 5])
        #expect(session.riddenSegments[1].ergTarget == 120)
        #expect(InterchangeRidePlan.segments(from: session)[1].holdsHeartRate)
    }

    @Test("Time in target in a hold segment is the heart rate's")
    func sr_5dba5bac_ak_n886_timeInTarget() throws {
        // 600 s at 110–118 W in a hold segment of 124–132 bpm planned from 125 W, heart rate in band.
        var samples = RideSamples()
        for second in 0..<600 {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: second < 300 ? 110 : 118, source: .pedals),
                cadence: nil, heartRate: RideLiveReadings.Value(value: 128, source: .strap)
            )
        }
        let span = RideMetrics.Span(index: 0, start: 0, end: 600)
        let figure = try #require(RideMetrics.segments(samples, spans: [span], planned: [Self.hold]).first)
        #expect(figure.timeInTarget?.power == nil)
        #expect(try #require(figure.timeInTarget?.heartRate) > 0.95)
        // The ride's share and the export's digest take the heart rate's there, the power's elsewhere.
        let segments = [
            RideResult.Segment(
                index: 0, seconds: 600, skipped: false,
                timeInTarget: .init(power: 0.5, cadence: nil, heartRate: nil)
            ),
            RideResult.Segment(
                index: 1, seconds: 1_800, skipped: false,
                timeInTarget: .init(power: nil, cadence: nil, heartRate: 0.9)
            )
        ]
        let share = try #require(RideAnalysis.targetShare(segments, holds: [1]))
        #expect(abs(share - (0.5 * 600 + 0.9 * 1_800) / 2_400) < 1e-9)
        #expect(RideAnalysis.targetShare(segments, holds: []) == 0.5)

        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = [Self.warmUp, Self.hold]
        day.rideTemplateId = "custom-z2"
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        day.rideResult = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(2_400), durationSeconds: 2_400,
            segments: segments
        )
        day.status = .completed
        let session = try #require(InterchangeRidePlan.plan(of: day))
        // The hold segment is the ride's only work interval (the warm-up is far below it).
        let digest = try #require(InterchangeRideDigest(session))
        #expect(abs(try #require(digest.inTarget) - 0.9) < 1e-9)
        #expect(digest.intervals.first?.inTarget == 0.9)
        #expect(digest.brakeWatts == 0)
    }

    /// A planned ride of a warm-up and a hold segment, under way.
    static func startedRide(_ context: ModelContext) -> TrainingDay {
        let ride = TrainingDay()
        context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = [warmUp, hold]
        RideDayActions.stampStart(ride, at: Date(timeIntervalSince1970: 1_790_000_000), profile: profile, context: context)
        return ride
    }
}
