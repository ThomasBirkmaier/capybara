import Testing
import Foundation
@testable import CapybaraTraining

/// Recorded rides replayed on the virtual trainer (issue #663). Each ride becomes an ERG plan
/// in one-minute blocks at the power that was ridden, and the rider pedals with the ride's own
/// cadence — every coast, stop and slow grind of a real ride, far more of them than any trainer
/// workout has — while faults hit the devices at random (the same ones for the same seed).
///
/// What has to hold on every ride, whatever happens: ERG is never written off as unsupported, a
/// wanted target is held again soon after every fault, no command strays from the plan by more
/// than the power match's cap, and the recording covers the whole ride.
enum RideReplay {
    struct Outcome {
        var seconds = 0
        /// Seconds an ERG target was planned.
        var ergSeconds = 0
        /// Times the rider stopped pedalling under an ERG target.
        var pedalStops = 0
        var faults = 0
        var sawUnsupported = false
        /// `RideSimulation.unheldSeconds()`.
        var unheld = 0
        /// `RideSimulation.overTargetSeconds()`: the rider pushed more than 5 % above the target.
        var overTarget = 0
        /// Power targets written that fit no planned target within the power match's cap.
        var strayCommands = 0
        var recorded = 0
        var elapsed: TimeInterval = 0
        /// What the FIT file of the ride gets wrong (`RideRecordingReplay.fitProblems`).
        var fitProblems: [String] = []

        /// Whether everything held that has to hold on a ride of `length` seconds.
        func holds(length: Int) -> Bool {
            !sawUnsupported && unheld == 0 && strayCommands == 0
                && abs(elapsed - Double(length)) < 1 && recorded >= length && fitProblems.isEmpty
        }
    }

    static let block = 60
    /// Longer rides are cut here, to keep the replay of a whole archive short.
    static let limit = 3 * 3_600

    /// One-minute blocks: ERG at the mean of what was pedalled (to 5 W), free where the ride
    /// mostly stood or coasted.
    static func plan(for power: [Int?]) -> [RideSegment] {
        var segments: [RideSegment] = []
        var start = 0
        while start < power.count {
            let end = min(start + block, power.count)
            let pedalled = power[start..<end].compactMap { $0 }.filter { $0 > 0 }
            let mean = pedalled.isEmpty ? 0 : pedalled.reduce(0, +) / pedalled.count
            let name = "Block \(segments.count + 1)"
            if pedalled.count * 2 >= end - start, mean >= 60 {
                let watts = min(600, (mean + 2) / 5 * 5)
                segments.append(RideSegment(name: name, seconds: end - start, mode: .erg, ergWatts: watts))
            } else {
                segments.append(RideSegment(name: name, seconds: end - start, mode: .free))
            }
            start = end
        }
        return segments
    }

    /// A fault every few minutes, drawn from `seed`.
    static func faults(seed: UInt64, length: Int) -> [(at: TimeInterval, fault: VirtualSensors.Fault)] {
        var random = SeededGenerator(seed: seed)
        var result: [(at: TimeInterval, fault: VirtualSensors.Fault)] = []
        var time = Double.random(in: 120...600, using: &random)
        while time < Double(length) - 120 {
            result.append((time, fault(using: &random)))
            time += Double.random(in: 240...900, using: &random)
        }
        return result
    }

    private static func fault(using random: inout SeededGenerator) -> VirtualSensors.Fault {
        let devices = VirtualSensors.Device.allCases
        let device = devices[Int.random(in: 0..<devices.count, using: &random)]
        let seconds = Double(Int.random(in: 5...30, using: &random))
        switch Int.random(in: 0..<8, using: &random) {
        case 0, 1: return .dropout(device, seconds: seconds)
        case 2: return .linkLoss(device, seconds: seconds)
        case 3: return .linkLoss(.trainer, seconds: seconds)
        case 4: return .powerCut(seconds: seconds + 10)
        case 5: return .takeOver(seconds: seconds * 2, announced: Bool.random(using: &random))
        case 6: return .reject(opCode: 0x05, result: .failed, times: Int.random(in: 1...3, using: &random))
        default: return .silentControlPoint(seconds: seconds / 2)
        }
    }

    /// Replays `series`; nil when it has no power to ride or nothing to hold in ERG.
    @MainActor
    static func replay(_ series: ActivitySeries, seed: UInt64) -> Outcome? {
        guard let rider = VirtualRider.replaying(series) else { return nil }
        let length = min(series.power.count, limit)
        let segments = plan(for: Array(series.power.prefix(length)))
        let targets = Set(segments.compactMap { $0.mode == .erg ? $0.ergTarget : nil })
        guard !targets.isEmpty else { return nil }

        let simulation = RideSimulation(segments: segments, rider: rider, seed: seed)
        let schedule = faults(seed: seed, length: length)
        for entry in schedule { simulation.schedule(.fault(entry.fault), at: entry.at) }
        simulation.run(for: TimeInterval(length) + 5)
        simulation.finish()

        var outcome = Outcome()
        outcome.seconds = length
        outcome.faults = schedule.count
        outcome.ergSeconds = simulation.seconds.filter { $0.target != nil }.count
        var wasPedalling = true
        for second in simulation.seconds {
            if second.target != nil, wasPedalling, !second.pedalling { outcome.pedalStops += 1 }
            wasPedalling = second.pedalling
        }
        outcome.sawUnsupported = simulation.seconds.contains { $0.status == .unsupported }
        outcome.unheld = simulation.unheldSeconds().count
        outcome.overTarget = simulation.overTargetSeconds().count
        for case .targetPower(let watts) in simulation.written {
            let fits = targets.contains { abs(Double(watts - $0)) <= PowerMatch.maxShare * Double($0) + 1.5 }
            if !fits { outcome.strayCommands += 1 }
        }
        outcome.recorded = simulation.recorder.samples.count
        outcome.elapsed = simulation.elapsed
        outcome.fitProblems = RideRecordingReplay.fitProblems(saved: simulation.savedRide())
        return outcome
    }

    /// A made-up ride with what outdoor rides have: steady stretches, short coasts, stops with
    /// nothing recorded, and slow grinding.
    static func outdoorLike(seed: UInt64, minutes: Int) -> ActivitySeries {
        var random = SeededGenerator(seed: seed)
        let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
        var points: [ActivityPoint] = []
        var second = 0
        while second < minutes * 60 {
            let kind = Int.random(in: 0..<10, using: &random)
            var length = Int.random(in: 20...240, using: &random)
            var watts = Int.random(in: 120...320, using: &random)
            var cadence = Int.random(in: 75...100, using: &random)
            switch kind {
            case 0:
                // A stop: the file has nothing here.
                second += Int.random(in: 20...90, using: &random)
                continue
            case 1, 2:
                length = Int.random(in: 2...15, using: &random)
                watts = 0
                cadence = 0
            case 3:
                length = Int.random(in: 20...90, using: &random)
                watts = Int.random(in: 250...350, using: &random)
                cadence = Int.random(in: 45...60, using: &random)
            default:
                break
            }
            for offset in 0..<length {
                let jitter = watts == 0 ? 0 : Int.random(in: -watts / 10...watts / 10, using: &random)
                points.append(ActivityPoint(
                    time: start.addingTimeInterval(TimeInterval(second + offset)),
                    heartRate: 110 + watts / 5, cadence: cadence, power: watts + jitter
                ))
            }
            second += length
        }
        return ActivitySeries(points: points, start: start)
    }
}

@Suite("RideReplay")
@MainActor
struct RideReplayTests {

    static func summary(_ title: String, rides: Int, total: RideReplay.Outcome, took: Duration) -> String {
        let hours = Double(total.seconds) / 3_600
        return """
            \(title): \(rides) rides, \(String(format: "%.1f", hours)) h ridden in \(took), \
            \(total.ergSeconds) s under an ERG target, \(total.pedalStops) pedal stops, \
            \(total.faults) faults; unheld \(total.unheld) s, over target \(total.overTarget) s, \
            stray commands \(total.strayCommands)
            """
    }

    static func add(_ outcome: RideReplay.Outcome, to total: inout RideReplay.Outcome) {
        total.seconds += outcome.seconds
        total.ergSeconds += outcome.ergSeconds
        total.pedalStops += outcome.pedalStops
        total.faults += outcome.faults
        total.unheld += outcome.unheld
        total.overTarget += outcome.overTarget
        total.strayCommands += outcome.strayCommands
    }

    @Test("The plan of a ride: ERG at what was pedalled, free where it stood")
    func sr_4e5d0012_ak_p9qc_plan() {
        var power = [Int?](repeating: 203, count: 60)
        power += [Int?](repeating: nil, count: 60)
        power += [Int?](repeating: 0, count: 40)
        power += [Int?](repeating: 300, count: 50)
        let segments = RideReplay.plan(for: power)
        #expect(segments.map(\.seconds) == [60, 60, 60, 30])
        #expect(segments.map(\.mode) == [.erg, .free, .free, .erg])
        #expect(segments.first?.ergTarget == 205)
        #expect(segments.last?.ergTarget == 300)
    }

    @Test("Made-up outdoor rides with random faults: ERG and the recording hold on every one")
    func sr_4e5d0012_ak_p9qc_outdoorLikeRides() throws {
        let clock = ContinuousClock()
        var total = RideReplay.Outcome()
        var rides = 0
        let took = clock.measure {
            for seed in UInt64(1)...8 {
                let series = RideReplay.outdoorLike(seed: seed, minutes: 60)
                guard let outcome = RideReplay.replay(series, seed: seed) else { continue }
                rides += 1
                Self.add(outcome, to: &total)
                let length = min(series.power.count, RideReplay.limit)
                #expect(!outcome.sawUnsupported, "ride \(seed)")
                #expect(outcome.unheld == 0, "ride \(seed)")
                #expect(outcome.strayCommands == 0, "ride \(seed)")
                #expect(abs(outcome.elapsed - Double(length)) < 1, "ride \(seed)")
                #expect(outcome.recorded >= length, "ride \(seed)")
                #expect(outcome.fitProblems.isEmpty, "ride \(seed): \(outcome.fitProblems)")
            }
        }
        #expect(rides == 8)
        #expect(total.pedalStops > 20)
        print(Self.summary("Made-up outdoor rides", rides: rides, total: total, took: took))
    }
}
