import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #468: the hint when heart rate and power don't match, the form change it applies
/// during the ride, and what the result and the export keep of it.
@Suite("RideFormAdvisor")
@MainActor
struct RideFormAdvisorTests {

    /// FTP 250 W: Z2 138–187 W. Max HR 190: Z2 114–132, Z4 152–170 bpm.
    nonisolated private static let profile = PowerProfile(thresholdWatts: 250, maxHeartRate: 190)
    /// 20 min in Z2 (160–180 W).
    nonisolated private static let steady = RideSegment(name: "Endurance", seconds: 1_200, mode: .erg, power: .init(160, 180))

    private static func value(_ value: Double, _ source: RideSensorSource) -> RideLiveReadings.Value {
        RideLiveReadings.Value(value: value, source: source)
    }

    /// `seconds` seconds at `watts` and `bpm`.
    private static func recording(seconds: Int, watts: Double = 170, bpm: Double?) -> RideSamples {
        var samples = RideSamples()
        for second in 0..<seconds {
            samples.record(
                second: second, power: value(watts, .trainer), cadence: nil,
                heartRate: bpm.map { value($0, .strap) }
            )
        }
        return samples
    }

    private static func advice(
        _ samples: RideSamples, segment: RideSegment = steady, mode: RideSegment.Mode = .erg,
        into: Int? = nil, profile: PowerProfile? = profile, memory: RideFormAdvisor.Memory = .init()
    ) -> RideFormAdvisor.Advice? {
        RideFormAdvisor.advice(
            at: .init(segment: segment, index: 1, mode: mode, intoSegment: into ?? samples.count),
            second: samples.count, samples: samples, profile: profile, memory: memory
        )
    }

    @Test("Heart rate two zones above the power for 3 min suggests −5 %")
    func sr_79b7fc54_ak_vvq7_lower() {
        // 170 W is Z2, 160 bpm is Z4.
        let samples = Self.recording(seconds: 240, bpm: 160)
        #expect(Self.advice(samples) == .init(segment: 1, direction: .lower))
        #expect(RideFormAdvisor.Direction.lower.percent == -5)
        // One zone apart is fine.
        #expect(Self.advice(Self.recording(seconds: 240, bpm: 140)) == nil)
    }

    @Test("Heart rate two zones below an easy power suggests +3 %, not in a hard segment")
    func sr_79b7fc54_ak_vvq7_raise() {
        // 170 W is Z2, 100 bpm is Z1 — only one zone; at 230 W (Z4) with 125 bpm (Z2) two below.
        let tempo = RideSegment(name: "Tempo", seconds: 1_200, mode: .erg, power: .init(200, 220))
        let low = Self.recording(seconds: 240, watts: 230, bpm: 125)
        #expect(Self.advice(low, segment: tempo) == .init(segment: 1, direction: .raise))
        #expect(RideFormAdvisor.Direction.raise.percent == 3)
        // A threshold segment (target Z4) never gets a raise.
        let threshold = RideSegment(name: "Threshold", seconds: 1_200, mode: .erg, power: .init(240, 260))
        #expect(Self.advice(low, segment: threshold) == nil)
    }

    @Test("No hint before 3 min, in short, free or untargeted rides, or without strap and profile")
    func sr_79b7fc54_ak_x4b0_conditions() {
        let high = Self.recording(seconds: 240, bpm: 160)
        #expect(Self.advice(high, into: 179) == nil)
        #expect(Self.advice(high, segment: RideSegment(name: "Short", seconds: 300, mode: .erg)) == nil)
        #expect(Self.advice(high, mode: .free) == nil)
        #expect(Self.advice(high, profile: PowerProfile(thresholdWatts: 250)) == nil)
        #expect(Self.advice(high, profile: nil) == nil)
        #expect(Self.advice(Self.recording(seconds: 240, bpm: nil)) == nil)
        // Too few paired seconds in the window (a strap that dropped out).
        var patchy = Self.recording(seconds: 60, bpm: nil)
        for second in 60..<240 {
            patchy.record(
                second: second, power: Self.value(170, .trainer), cadence: nil,
                heartRate: second < 80 ? nil : Self.value(160, .strap)
            )
        }
        #expect(Self.advice(patchy) == nil)
    }

    @Test("Locks: one hint per segment, none in a declined direction, one on screen at a time")
    func sr_79b7fc54_ak_x4b0_locks() {
        let high = Self.recording(seconds: 240, bpm: 160)
        var memory = RideFormAdvisor.Memory()
        let advice = RideFormAdvisor.Advice(segment: 1, direction: .lower)
        memory.show(advice)
        #expect(memory.pending(in: 1) == advice)
        #expect(memory.pending(in: 2) == nil)
        #expect(Self.advice(high, memory: memory) == nil)

        memory.decline()
        #expect(memory.pending == nil)
        #expect(memory.declined == [.lower])
        #expect(memory.hintedSegments == [1])
        #expect(Self.advice(high, memory: RideFormAdvisor.Memory(declined: [.lower])) == nil)

        var taken = RideFormAdvisor.Memory()
        taken.show(advice)
        taken.accept()
        #expect(taken.declined.isEmpty)
        #expect(Self.advice(high, memory: taken) == nil)
    }

    @Test("The memory survives the ride state, and an older state without it still decodes")
    func sr_79b7fc54_ak_x4b0_rideState() throws {
        let dayID = UUID()
        var memory = RideFormAdvisor.Memory()
        memory.show(.init(segment: 2, direction: .raise))
        let raw = ActiveRideState(dayId: dayID, skips: [12], formAdvice: memory).encoded()
        #expect(ActiveRideState.formAdvice(in: raw, forDayID: dayID) == memory)
        #expect(ActiveRideState.formAdvice(in: raw, forDayID: UUID()) == RideFormAdvisor.Memory())

        let legacy = #"{"dayId":"\#(dayID.uuidString)","skips":[12]}"#
        let decoded = try #require(ActiveRideState.decode(legacy))
        #expect(decoded.formAdvice == nil)
        #expect(ActiveRideState.formAdvice(in: legacy, forDayID: dayID) == RideFormAdvisor.Memory())
    }

    @Test("A change moves the targets from its segment on, rounded to 5 W")
    func sr_79b7fc54_ak_tc21_applyChange() {
        let warmUp = RideSegment(name: "Warm-up", seconds: 600, mode: .erg, power: .init(140, 160))
        let erg = RideSegment(name: "Hold", seconds: 600, mode: .erg, power: .init(200, 220), ergWatts: 210)
        let segments = [warmUp, Self.steady, erg]
        let changed = RideFormChange.apply([RideFormChange(segment: 1, second: 800, percent: -5)], to: segments)
        #expect(changed[0] == warmUp)
        #expect(changed[1].power == TargetCorridor.Range(150, 170)) // 152, 171
        #expect(changed[2].power == TargetCorridor.Range(190, 210)) // 190, 209
        #expect(changed[2].ergWatts == 200) // 199.5
        #expect(RideFormChange.apply([], to: segments) == segments)
        // Two changes multiply.
        let twice = RideFormChange.apply(
            [RideFormChange(segment: 1, second: 800, percent: -5), RideFormChange(segment: 2, second: 1_300, percent: 3)],
            to: segments
        )
        #expect(twice[2].ergWatts == PowerProfile.roundedToFive(210 * 0.95 * 1.03))
    }

    @Test("The day keeps its changes for the result; a fresh start or a discard clears them")
    func sr_79b7fc54_ak_tc21_dayLifecycle() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let ride = TrainingDay(); context.insert(ride)
        ride.sessionType = .cycling
        ride.rideSegments = [Self.steady, Self.steady]

        // Not under way: nothing changes.
        RideDayActions.changeForm(by: -5, from: 1, at: 600, on: ride, context: context)
        #expect(ride.rideFormChanges.isEmpty)

        let now = Date(timeIntervalSince1970: 1_790_000_000)
        RideDayActions.stampStart(ride, at: now, profile: Self.profile, context: context)
        RideDayActions.changeForm(by: -5, from: 1, at: 600, on: ride, context: context)
        #expect(ride.rideFormChanges == [RideFormChange(segment: 1, second: 600, percent: -5)])
        #expect(ride.effectiveRideSegments[0].power == Self.steady.power)
        #expect(ride.effectiveRideSegments[1].power == TargetCorridor.Range(150, 170))

        let fresh = ModelContext(container)
        let fetched = try #require(try fresh.fetch(FetchDescriptor<TrainingDay>()).first)
        #expect(fetched.rideFormChanges.count == 1)

        RideDayActions.discardStart(ride, context: context)
        #expect(ride.rideFormChanges.isEmpty)
        RideDayActions.stampStart(ride, at: now, profile: Self.profile, context: context)
        RideDayActions.changeForm(by: 3, from: 0, at: 300, on: ride, context: context)
        RideDayActions.stampStart(ride, at: now.addingTimeInterval(60), profile: Self.profile, context: context)
        #expect(ride.rideFormChanges.isEmpty)
    }

    @Test("The export lists the changes and the heart-rate decoupling")
    func sr_79b7fc54_ak_tc21_export() throws {
        let day = TrainingDay()
        day.sessionType = .cycling
        day.rideSegments = [Self.steady]
        day.rideFormChanges = [RideFormChange(segment: 0, second: 400, percent: -5)]
        // 10 min: the heart rate drifts from 130 to 140 bpm at the same 170 W.
        var samples = RideSamples()
        for second in 0..<600 {
            samples.record(
                second: second, power: Self.value(170, .trainer), cadence: nil,
                heartRate: Self.value(second < 300 ? 130 : 140, .strap)
            )
        }
        day.rideSamples = samples
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        day.rideResult = RideResult(
            source: .trainer, startedAt: start, finishedAt: start.addingTimeInterval(600), durationSeconds: 600,
            avgPower: 170, avgHeartRate: 135, segments: [RideResult.Segment(index: 0, seconds: 600, skipped: false)]
        )
        day.status = .completed
        let result = try #require(InterchangeRidePlan.plan(of: day)?.result)
        #expect(result.formChanges == [.init(segmentIndex: 0, atSecond: 400, percent: -5)])
        // (170/130 − 170/140) / (170/130) = 7.1 %.
        #expect(result.decouplingPercent == 7.1)

        day.rideFormChanges = []
        day.rideSamples = nil
        let plain = try #require(InterchangeRidePlan.plan(of: day)?.result)
        #expect(plain.formChanges == nil)
        #expect(plain.decouplingPercent == nil)
    }
}
