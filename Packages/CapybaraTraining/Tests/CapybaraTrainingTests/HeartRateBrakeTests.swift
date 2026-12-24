import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #852: the heart-rate brake of long easy ERG segments: where it works, its limit, the
/// slow steps down and up, its floor, a missing strap, the carried cut, what the day and the
/// export keep, switching it off, and the form hint it replaces.
@Suite("HeartRateBrake")
@MainActor
struct HeartRateBrakeTests {

    /// FTP 200 W (brake below 150 W), LTHR 160: zone 3 from 134.4 bpm.
    nonisolated private static let profile = PowerProfile(thresholdWatts: 200, maxHeartRate: 190, thresholdHeartRate: 160)
    /// 30 min ERG at 140 W: floor −20 W (15 % = 21 W, rounded down to 5 W).
    nonisolated private static let endurance = RideSegment(name: "Endurance", seconds: 1_800, mode: .erg, ergWatts: 140)
    nonisolated private static let interval = RideSegment(name: "Interval", seconds: 300, mode: .erg, ergWatts: 230)

    /// One second per value: power 140 W, the heart rate as given (nil = no strap value).
    private static func recording(_ heartRates: [Double?]) -> RideSamples {
        var samples = RideSamples()
        for (second, bpm) in heartRates.enumerated() {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: 140, source: .trainer), cadence: nil,
                heartRate: bpm.map { RideLiveReadings.Value(value: $0, source: .strap) }
            )
        }
        return samples
    }

    private static func steady(_ bpm: Double, seconds: Int = 400) -> RideSamples {
        recording(Array(repeating: bpm, count: seconds))
    }

    private static func action(
        _ samples: RideSamples, planned: RideSegment = endurance, index: Int = 0, into: Int? = nil,
        changes: [RideFormChange] = [], memory: HeartRateBrake.Memory = .init()
    ) -> HeartRateBrake.Action? {
        HeartRateBrake.action(
            at: .init(planned: planned, index: index, mode: .erg, intoSegment: into ?? samples.count, second: samples.count),
            samples: samples, profile: profile, changes: changes, memory: memory
        )
    }

    private static func step(_ segment: Int, _ watts: Int, at second: Int = 100) -> RideFormChange {
        RideFormChange(segment: segment, second: second, percent: 0, watts: watts)
    }

    @Test("Works only in long easy ERG segments with zones, until switched off")
    func sr_c4443c8e_ak_wp5w_whereItWorks() {
        let memory = HeartRateBrake.Memory()
        #expect(HeartRateBrake.applies(to: Self.endurance, mode: .erg, profile: Self.profile, memory: memory))
        let short = RideSegment(name: "Short", seconds: 1_199, mode: .erg, ergWatts: 140)
        #expect(!HeartRateBrake.applies(to: short, mode: .erg, profile: Self.profile, memory: memory))
        #expect(!HeartRateBrake.applies(to: Self.endurance, mode: .free, profile: Self.profile, memory: memory))
        // 150 W is 75 % of the FTP: tempo, not easy.
        let tempo = RideSegment(name: "Tempo", seconds: 1_800, mode: .erg, ergWatts: 150)
        #expect(!HeartRateBrake.applies(to: tempo, mode: .erg, profile: Self.profile, memory: memory))
        #expect(HeartRateBrake.applies(
            to: RideSegment(name: "Easy", seconds: 1_800, mode: .erg, ergWatts: 145), mode: .erg,
            profile: Self.profile, memory: memory
        ))
        #expect(!HeartRateBrake.applies(
            to: Self.endurance, mode: .erg, profile: PowerProfile(thresholdWatts: 200), memory: memory
        ))
        #expect(!HeartRateBrake.applies(
            to: Self.endurance, mode: .erg, profile: PowerProfile(maxHeartRate: 190), memory: memory
        ))
        #expect(!HeartRateBrake.applies(to: Self.endurance, mode: .erg, profile: nil, memory: memory))
        #expect(!HeartRateBrake.applies(
            to: Self.endurance, mode: .erg, profile: Self.profile, memory: HeartRateBrake.Memory(isOff: true)
        ))
        // A planned heart-rate target alone isn't enough: the profile needs an LTHR or maximum.
        let withTarget = RideSegment(name: "Easy", seconds: 1_800, mode: .erg, ergWatts: 140, heartRate: .init(120, 130))
        #expect(!HeartRateBrake.applies(
            to: withTarget, mode: .erg, profile: PowerProfile(thresholdWatts: 200), memory: memory
        ))
        // A segment without a target can't be held.
        let untargeted = RideSegment(name: "Spin", seconds: 1_800, mode: .erg)
        #expect(!HeartRateBrake.applies(to: untargeted, mode: .erg, profile: Self.profile, memory: memory))
    }

    @Test("The limit is the planned heart-rate target's top, else the start of zone 3")
    func sr_c4443c8e_ak_jypd_limit() throws {
        let fromThreshold = try #require(HeartRateBrake.limit(of: Self.endurance, profile: Self.profile))
        #expect(abs(fromThreshold - 134.4) < 0.01)
        let fromMaximum = try #require(HeartRateBrake.limit(of: Self.endurance, profile: PowerProfile(maxHeartRate: 190)))
        #expect(abs(fromMaximum - 133) < 0.01)
        let planned = RideSegment(
            name: "Endurance", seconds: 1_800, mode: .erg, ergWatts: 140, heartRate: .init(120, 130)
        )
        #expect(HeartRateBrake.limit(of: planned, profile: Self.profile) == 130)
        #expect(HeartRateBrake.limit(of: Self.endurance, profile: PowerProfile(thresholdWatts: 200)) == nil)
    }

    @Test("Heart rate at the limit for 2 min, from 5 min in and 2 min after the last step: −5 W")
    func sr_c4443c8e_ak_mppp_lower() {
        let high = Self.steady(140)
        #expect(Self.action(high) == .lower)
        #expect(HeartRateBrake.Action.lower.watts == -5)
        // Not in the first 5 minutes of the segment.
        #expect(Self.action(high, into: 299) == nil)
        // Only 100 s above the limit.
        let rising = Self.recording(Array(repeating: 120, count: 300) + Array(repeating: 140, count: 100))
        #expect(Self.action(rising) == nil)
        // At the limit counts (134.4 bpm; the strap gives whole beats): 135 does, 134 doesn't.
        #expect(Self.action(Self.steady(135)) == .lower)
        #expect(Self.action(Self.steady(134)) == nil)
        // The last step was only 50 s ago.
        #expect(Self.action(high, memory: HeartRateBrake.Memory(lastStepSecond: 350)) == nil)
        #expect(Self.action(high, memory: HeartRateBrake.Memory(lastStepSecond: 280)) == .lower)
        // The step moves only the target of its own segment.
        let moved = RideFormChange.apply([Self.step(0, -5)], to: [Self.endurance, Self.interval])
        #expect(moved[0].ergTarget == 135)
        #expect(moved[1] == Self.interval)
    }

    @Test("Below the plan, heart rate 5 bpm under the limit for 3 min: +5 W, never above the plan")
    func sr_c4443c8e_ak_r1qs_raise() {
        let low = Self.steady(125)
        let cut = [Self.step(0, -5), Self.step(0, -5)]
        #expect(Self.action(low, changes: cut) == .raise)
        #expect(HeartRateBrake.Action.raise.watts == 5)
        // At the plan nothing rises.
        #expect(Self.action(low) == nil)
        // 131 bpm is under the limit, but not by 5 bpm.
        #expect(Self.action(Self.steady(131), changes: cut) == nil)
        // The last step was only 100 s ago.
        #expect(Self.action(low, changes: cut, memory: HeartRateBrake.Memory(lastStepSecond: 300)) == nil)
        // Down for 120 s and up only after 180 s.
        let recovering = Self.recording(Array(repeating: 140, count: 250) + Array(repeating: 125, count: 150))
        #expect(Self.action(recovering, changes: cut) == nil)
    }

    @Test("At 15 % below the plan the target holds and the athlete is told once")
    func sr_c4443c8e_ak_pkj8_floor() throws {
        #expect(HeartRateBrake.floorWatts(of: Self.endurance) == -20)
        #expect(HeartRateBrake.floorWatts(of: RideSegment(name: "Easy", seconds: 1_800, mode: .erg, ergWatts: 100)) == -15)
        let high = Self.steady(140)
        let atFloor = Array(repeating: Self.step(0, -5), count: 4)
        #expect(Self.action(high, changes: Array(atFloor.prefix(3))) == .lower)
        #expect(Self.action(high, changes: atFloor) == .floorReached)
        #expect(Self.action(high, changes: atFloor, memory: HeartRateBrake.Memory(floorNoticeShown: true)) == nil)

        // The notice changes no target and is kept with the ride.
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(context)
        ride.rideFormChanges = atFloor
        let result = RideDayActions.checkBrake(
            at: .init(planned: Self.endurance, index: 0, mode: .erg, intoSegment: 400, second: 400),
            reading: (high, Self.profile), on: ride, memory: .init(), context: context
        )
        #expect(!result.changed)
        #expect(result.memory.floorNoticeShown)
        #expect(ride.rideFormChanges == atFloor)
    }

    @Test("With fewer than 45 heart-rate seconds in the last 60 nothing changes")
    func sr_c4443c8e_ak_wm1d_noStrap() {
        // 40 of every 60 seconds carry a value.
        let patchy = Self.recording((0..<400).map { $0 % 60 < 40 ? 140 : nil })
        #expect(Self.action(patchy) == nil)
        #expect(Self.action(patchy, changes: [Self.step(0, -5)]) == nil)
        let fortyFive = Self.recording(Array(repeating: nil, count: 15) + Array(repeating: 140, count: 45))
        #expect(HeartRateBrake.meanHeartRate(fortyFive, before: 60) == 140)
        let fortyFour = Self.recording(Array(repeating: nil, count: 16) + Array(repeating: 140, count: 44))
        #expect(HeartRateBrake.meanHeartRate(fortyFour, before: 60) == nil)
        #expect(Self.action(Self.recording(Array(repeating: nil, count: 400))) == nil)
    }

    @Test("A cut carries into the next brake segment, at most to its floor; segments between keep their plan")
    func sr_c4443c8e_ak_gmns_carry() throws {
        let earlier = [Self.step(0, -5), Self.step(0, -5), Self.step(0, -5)]
        let samples = Self.steady(120, seconds: 10)
        #expect(Self.action(samples, index: 2, into: 10, changes: earlier) == .carry(watts: -15))
        // A smaller segment carries at most its own floor (60 W: −5 W).
        let small = RideSegment(name: "Easy", seconds: 1_800, mode: .erg, ergWatts: 60)
        #expect(Self.action(samples, planned: small, index: 2, into: 10, changes: earlier) == .carry(watts: -5))
        // Once carried, it isn't carried again.
        #expect(Self.action(samples, index: 2, into: 10, changes: earlier + [Self.step(2, -15)]) == nil)
        // A cut given back in full carries nothing.
        #expect(Self.action(samples, index: 2, into: 10, changes: earlier + [Self.step(0, 15)]) == nil)
        // A skip into segment 2 taken back: the carried cut goes and is carried afresh later.
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(context)
        ride.rideSegments = [Self.endurance, Self.interval, Self.endurance]
        ride.rideFormChanges = earlier + [Self.step(2, -15)]
        #expect(RideDayActions.dropBrakeSteps(after: 0, on: ride, context: context))
        #expect(ride.rideFormChanges == earlier)
        #expect(!RideDayActions.dropBrakeSteps(after: 0, on: ride, context: context))
        let applied = RideFormChange.apply(
            earlier + [Self.step(2, -15)], to: [Self.endurance, Self.interval, Self.endurance]
        )
        #expect(applied[0].ergTarget == 125)
        #expect(applied[1] == Self.interval)
        #expect(applied[2].ergTarget == 125)
    }

    @Test("The day keeps the steps, the result summarizes them, the export lists them in watts")
    func sr_c4443c8e_ak_syrh_storedAndExported() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(context)
        let result = RideDayActions.checkBrake(
            at: .init(planned: Self.endurance, index: 0, mode: .erg, intoSegment: 400, second: 400),
            reading: (Self.steady(140), Self.profile), on: ride, memory: .init(), context: context
        )
        #expect(result.changed)
        #expect(result.memory.lastStepSecond == 400)
        #expect(ride.rideFormChanges == [RideFormChange(segment: 0, second: 400, percent: 0, watts: -5)])
        #expect(ride.effectiveRideSegments[0].ergTarget == 135)
        #expect(ride.rideSegmentsBeforeBrake[0].ergTarget == 140)

        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideFormChanges.first?.watts == -5)

        // Lowest and last cut per segment; form changes stay apart.
        let mixed = [
            Self.step(0, -5), Self.step(0, -5), Self.step(0, 5),
            RideFormChange(segment: 1, second: 900, percent: -5),
            Self.step(2, -5)
        ]
        #expect(HeartRateBrake.summaries(mixed) == [
            .init(segment: 0, lowestWatts: -10, lastWatts: -5), .init(segment: 2, lowestWatts: -5, lastWatts: -5)
        ])
        // A form change still moves every later segment by percent; a brake step only its own.
        let applied = RideFormChange.apply(mixed, to: [Self.endurance, Self.endurance, Self.endurance])
        #expect(applied[0].ergTarget == 135)
        #expect(applied[1].ergTarget == 135) // 133 rounded to 5
        #expect(applied[2].ergTarget == 130)

        // Time in target judges each second against the target in force then: 200 s at 140 W
        // before a −10 W step, 200 s at 130 W after it, in a 135–145 W segment.
        let corridor = RideSegment(name: "Endurance", seconds: 1_800, mode: .erg, power: .init(135, 145))
        var ridden = RideSamples()
        for second in 0..<400 {
            ridden.record(
                second: second, power: RideLiveReadings.Value(value: second < 200 ? 140 : 130, source: .trainer),
                cadence: nil, heartRate: nil
            )
        }
        let brakeSteps = [Self.step(0, -10, at: 200)]
        let effective = RideFormChange.apply(brakeSteps, to: [corridor])
        let span = RideMetrics.Span(index: 0, start: 0, end: 400)
        let judged = try #require(
            RideMetrics.segments(ridden, spans: [span], planned: effective, brakeSteps: brakeSteps).first?.timeInTarget?.power
        )
        #expect(judged > 0.95)
        let againstFinal = try #require(
            RideMetrics.segments(ridden, spans: [span], planned: effective).first?.timeInTarget?.power
        )
        // Against the final cut (125–135 W) the first 200 s lie 5 W above the band; since #1059
        // they still count in part (5 of the 13 W fade lost), so the share drops to about 0.81.
        #expect(againstFinal < 0.85)

        RideDayActions.discardStart(ride, context: context)
        #expect(ride.rideFormChanges.isEmpty)

        // Export.
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = [Self.endurance]
        day.rideFormChanges = [Self.step(0, -5, at: 400)]
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        day.rideResult = RideResult(
            source: .manual, startedAt: start, finishedAt: start.addingTimeInterval(1_800), durationSeconds: 1_800,
            avgPower: 138, avgHeartRate: 132, segments: [RideResult.Segment(index: 0, seconds: 1_800, skipped: false)]
        )
        day.status = .completed
        let exported = try #require(InterchangeRidePlan.plan(of: day)?.result)
        #expect(exported.formChanges == [.init(segmentIndex: 0, atSecond: 400, percent: 0, watts: -5)])
        // A form change from before #852 has no watts and decodes as before.
        let legacy = #"[{"segment":1,"second":800,"percent":-5}]"#
        let decoded = try JSONDecoder().decode([RideFormChange].self, from: Data(legacy.utf8))
        #expect(decoded == [RideFormChange(segment: 1, second: 800, percent: -5)])
        #expect(!decoded[0].isBrakeStep)
    }

    @Test("Switched off: the running segment returns to its plan and no step follows")
    func sr_c4443c8e_ak_y633_switchOff() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = Self.startedRide(context)
        ride.rideFormChanges = [Self.step(0, -5), Self.step(0, -5)]
        let result = RideDayActions.switchBrakeOff(
            in: 0, at: 700, on: ride, memory: HeartRateBrake.Memory(lastStepSecond: 500), context: context
        )
        #expect(result.changed)
        #expect(result.memory.isOff)
        #expect(HeartRateBrake.cut(in: ride.rideFormChanges, segment: 0) == 0)
        #expect(ride.effectiveRideSegments[0].ergTarget == 140)
        #expect(Self.action(Self.steady(140), changes: ride.rideFormChanges, memory: result.memory) == nil)
        // Off without a cut changes no target.
        let untouched = RideDayActions.switchBrakeOff(in: 1, at: 800, on: ride, memory: .init(), context: context)
        #expect(!untouched.changed)
        #expect(untouched.memory.isOff)
        // The ride state keeps it; an older state without it still decodes.
        let dayID = UUID()
        let raw = ActiveRideState(dayId: dayID, heartRateBrake: result.memory).encoded()
        #expect(ActiveRideState.heartRateBrake(in: raw, forDayID: dayID) == result.memory)
        #expect(ActiveRideState.heartRateBrake(in: raw, forDayID: UUID()) == HeartRateBrake.Memory())
        let legacy = #"{"dayId":"\#(dayID.uuidString)","skips":[]}"#
        #expect(ActiveRideState.heartRateBrake(in: legacy, forDayID: dayID) == HeartRateBrake.Memory())
    }

    @Test("No form hint in a segment the brake works in")
    func sr_c4443c8e_ak_bys3_noFormHint() {
        // The form hint's own case: FTP 250, max HR 190, 170 W (Z2) at 160 bpm (Z4).
        let profile = PowerProfile(thresholdWatts: 250, maxHeartRate: 190)
        let segment = RideSegment(name: "Endurance", seconds: 1_200, mode: .erg, power: .init(160, 180))
        var samples = RideSamples()
        for second in 0..<240 {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: 170, source: .trainer), cadence: nil,
                heartRate: RideLiveReadings.Value(value: 160, source: .strap)
            )
        }
        let position = RideFormAdvisor.Position(segment: segment, index: 1, mode: .erg, intoSegment: 240)
        #expect(RideFormAdvisor.advice(
            at: position, second: 240, samples: samples, profile: profile, memory: .init()
        ) == .init(segment: 1, direction: .lower))
        #expect(HeartRateBrake.applies(to: segment, mode: .erg, profile: profile, memory: .init()))
        #expect(RideFormAdvisor.advice(
            at: position, second: 240, samples: samples, profile: profile, memory: .init(), brakeWorks: true
        ) == nil)
    }

    /// A planned ride of one brake segment and an interval, under way.
    private static func startedRide(_ context: ModelContext) -> TrainingDay {
        let ride = TrainingDay()
        context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = [endurance, interval]
        RideDayActions.stampStart(ride, at: Date(timeIntervalSince1970: 1_790_000_000), profile: profile, context: context)
        return ride
    }
}
