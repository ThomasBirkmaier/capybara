import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #936: the heart-rate hold in a closed loop with a synthetic rider, so that it is shown
/// to hold the band without swinging. The rider is made up, not a real ride: the heart rate
/// follows the power through a first-order lag, drifts up over the ride and carries noise from a
/// fixed seed. 10 minutes at 100 W come first, then 60 minutes of holding 124–132 bpm.
@Suite("HeartRateHold simulation")
struct HeartRateHoldSimulationTests {

    struct Rider {
        /// bpm per W in steady state.
        var gain = 0.4
        /// Time constant of the heart rate's answer in seconds.
        var lag = 66.0
        /// bpm per hour.
        var drift = 8.0
        /// The steady heart rate at 125 W at the start.
        var heartRateAt125 = 128.0
    }

    struct Outcome {
        /// Share of the seconds from minute 15 whose 60-second mean is within 1 bpm of the band.
        var inBand: Double
        var reversals: Int
        var steps: Int
        var lowest: Int
        var highest: Int
    }

    static let band = TargetCorridor.Range(124, 132)
    static let profile = PowerProfile(thresholdWatts: 200, thresholdHeartRate: 163)

    /// A deterministic generator (SplitMix64) for the noise.
    struct Noise {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            value ^= value >> 31
            return Double(value >> 11) / Double(1 << 53)
        }

        /// A standard normal value (Box–Muller).
        mutating func gaussian() -> Double {
            let first = max(next(), 1e-12), second = next()
            return sqrt(-2 * log(first)) * cos(2 * .pi * second)
        }
    }

    static func ride(_ rider: Rider, startWatts: Int, seed: UInt64 = 1) -> Outcome {
        let hold = RideSegment(
            name: "Endurance", seconds: 3_600, mode: .erg, power: .init(Double(startWatts), Double(startWatts)),
            ergWatts: startWatts, heartRate: band, heartRateHold: true
        )
        let warmUpSeconds = 600
        let base = rider.heartRateAt125 - rider.gain * 125
        var noise = Noise(state: seed)
        var samples = RideSamples()
        var changes: [RideFormChange] = []
        var memory = HeartRateHold.Memory()
        var lagged = 100.0
        var wander = 0.0
        var targets: [Int] = []
        for second in 0..<(warmUpSeconds + hold.seconds) {
            let inHold = second >= warmUpSeconds
            let target = inHold ? startWatts + HeartRateControl.watts(in: changes, segment: 1) : 100
            lagged += (Double(target) - lagged) / rider.lag
            wander = 0.9 * wander + 0.9 * noise.gaussian()
            let heartRate = base + rider.gain * lagged + rider.drift * Double(second) / 3_600 + wander
            samples.record(
                second: second, power: RideLiveReadings.Value(value: Double(target), source: .pedals), cadence: nil,
                heartRate: RideLiveReadings.Value(value: heartRate, source: .strap)
            )
            guard inHold else { continue }
            targets.append(target)
            let position = HeartRateControl.Position(
                planned: hold, index: 1, mode: .erg, intoSegment: second + 1 - warmUpSeconds, second: second + 1
            )
            let action = HeartRateHold.action(
                at: position, samples: samples, profile: profile, changes: changes, memory: memory
            )
            if action == .floorReached {
                memory.floorNoticeShown = true
            } else if let action {
                changes.append(RideFormChange(segment: 1, second: second + 1, percent: 0, watts: action.watts))
                memory.lastStepSecond = second + 1
            }
        }
        var inside = 0, judged = 0
        for second in (warmUpSeconds + 15 * 60)..<(warmUpSeconds + hold.seconds) {
            guard let mean = HeartRateControl.meanHeartRate(samples, before: second + 1) else { continue }
            judged += 1
            if mean >= band.lower - 1, mean <= band.upper + 1 { inside += 1 }
        }
        let deltas = changes.compactMap(\.watts)
        let reversals = zip(deltas, deltas.dropFirst()).filter { ($0 > 0) != ($1 > 0) }.count
        return Outcome(
            inBand: judged > 0 ? Double(inside) / Double(judged) : 0, reversals: reversals, steps: deltas.count,
            lowest: targets.min() ?? startWatts, highest: targets.max() ?? startWatts
        )
    }

    @Test("Holds the band from a start 20 W too high or too low, without swinging", arguments: [105, 145])
    func sr_5dba5bac_ak_xk2w_holdsTheBand(startWatts: Int) {
        for seed in UInt64(1)...3 {
            let outcome = Self.ride(Rider(), startWatts: startWatts, seed: seed)
            #expect(outcome.inBand >= 0.85, "seed \(seed): \(outcome.inBand)")
            #expect(outcome.reversals <= 1, "seed \(seed): \(outcome.reversals) reversals")
            #expect(outcome.steps >= 1)
        }
    }

    @Test(
        "Stays calm and within its limits for a slow or quick, weak or strong heart rate",
        arguments: [(0.2, 30.0), (0.2, 130.0), (0.8, 30.0), (0.8, 130.0)]
    )
    func sr_5dba5bac_ak_wjdf_robust(gain: Double, lag: Double) {
        for startWatts in [105, 145] {
            let outcome = Self.ride(Rider(gain: gain, lag: lag), startWatts: startWatts)
            #expect(outcome.reversals <= 2, "start \(startWatts): \(outcome.reversals) reversals")
            let floor = startWatts + HeartRateHold.floorWatts(
                of: RideSegment(name: "", seconds: 1, mode: .erg, ergWatts: startWatts)
            )
            #expect(outcome.lowest >= floor)
            #expect(outcome.highest <= max(150, startWatts))
        }
    }
}
