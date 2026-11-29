import Testing
import Foundation
@testable import CapybaraTraining

/// A recorded ride ridden again as a free ride on the virtual trainer (issue #666), to check what
/// the app makes of real curves: the rider pushes the ride's own watts second by second, pedals
/// without offset or noise measure them, and the app's recorder, result, analysis and FIT export
/// run as on a real ride.
///
/// Undisturbed, the figures of the recording have to be those of the ride that was replayed: work,
/// weighted power, the bests, the load, heart rate and decoupling. Disturbed — pauses by hand and
/// the device faults of `RideReplay` — nothing may be invented or lost beyond what was paused.
/// Either way the FIT file read back with the app's own importer has to hold the recording, with
/// every pause where it happened.
enum RideRecordingReplay {
    /// What a ride comes to; once for what the legs did, once for what the app recorded.
    struct Figures {
        var kilojoules = 0.0
        var weightedPower: Double?
        var bests = RideBests.Bests()
        var load: Double?
        var averageHeartRate: Double?
        var decoupling: Double?
    }

    struct Outcome {
        /// The ride's length on the wall clock.
        var seconds = 0
        var pauses = 0
        var faults = 0
        var truth = Figures()
        var recorded = Figures()
        /// The largest deviations of the recording from the ride, as shares (undisturbed only).
        var workDeviation = 0.0
        var weightedDeviation = 0.0
        var bestDeviation = 0.0
        /// In beats and in percentage points; nil where the ride's heart rate has holes.
        var heartRateDeviation: Double?
        var decouplingDeviation: Double?
        /// What didn't hold; empty on a ride the app handled right.
        var problems: [String] = []
    }

    static let partLength = 600
    /// The threshold the load is worked out with; any value does, it is the same on both sides.
    static let thresholdWatts = 250
    /// A ride's heart rate counts as whole from this share of its seconds.
    static let wholeHeartRate = 0.99

    /// A free ride of `seconds`, in ten-minute parts.
    static func freePlan(seconds: Int) -> [RideSegment] {
        stride(from: 0, to: seconds, by: partLength).enumerated().map { index, start in
            RideSegment(name: "Part \(index + 1)", seconds: min(partLength, seconds - start), mode: .free)
        }
    }

    /// Up to four pauses by hand, in whole seconds since the start, drawn from `seed`.
    static func handPauses(seed: UInt64, length: Int) -> [Range<Int>] {
        var random = SeededGenerator(seed: seed &+ 0x5EED)
        var result: [Range<Int>] = []
        var time = Int.random(in: 90...600, using: &random)
        while time < length - 300, result.count < 4 {
            let seconds = Int.random(in: 5...180, using: &random)
            result.append(time..<time + seconds)
            time += seconds + Int.random(in: 300...2_400, using: &random)
        }
        return result
    }

    /// Replays `series`; nil when it has no power or is shorter than a minute.
    @MainActor
    static func replay(_ series: ActivitySeries, seed: UInt64, disturbed: Bool) -> Outcome? {
        guard let rider = VirtualRider.replaying(series) else { return nil }
        let length = min(series.power.count, RideReplay.limit)
        guard length >= 60 else { return nil }

        let simulation = RideSimulation(
            segments: freePlan(seconds: length), rider: rider, seed: seed, exactPedals: true
        )
        let pauses = disturbed ? handPauses(seed: seed, length: length) : []
        let faults = disturbed ? RideReplay.faults(seed: seed, length: length) : []
        for pause in pauses {
            simulation.schedule(.pause, at: TimeInterval(pause.lowerBound))
            simulation.schedule(.resume, at: TimeInterval(pause.upperBound))
        }
        for entry in faults { simulation.schedule(.fault(entry.fault), at: entry.at) }
        let wallSeconds = length + 5
        simulation.run(for: TimeInterval(wallSeconds))
        simulation.finish()

        var outcome = Outcome()
        outcome.seconds = length
        outcome.pauses = pauses.count
        outcome.faults = faults.count

        // The ride stops at its plan's end, or runs to the last second when pauses held it up.
        let paused = pauses.reduce(0) { $0 + $1.count }
        let expected = min(length, wallSeconds - paused)
        if abs(simulation.elapsed - Double(expected)) >= 1 {
            outcome.problems.append("rode \(simulation.elapsed) s instead of \(expected) s")
        }
        if simulation.recorder.samples.count < expected {
            outcome.problems.append("recorded \(simulation.recorder.samples.count) of \(expected) s")
        }

        let saved = simulation.savedRide()
        // What the legs did while the stopwatch ran.
        let ridden = (0..<length).filter { second in !pauses.contains { $0.contains(second) } }
        let watts = ridden.map { Int(rider.effort(at: TimeInterval($0)).watts.rounded()) }
        let heartRate = ridden.map { series.heartRate.indices.contains($0) ? series.heartRate[$0] : nil }
        outcome.truth = figures(power: watts.map { Optional($0) }, heartRate: heartRate)
        outcome.recorded = figures(saved: saved, segments: simulation.segments)

        let beats = heartRate.compactMap { $0 }
        let heartRateIsWhole = Double(beats.count) >= wholeHeartRate * Double(max(1, heartRate.count))
        if disturbed {
            checkDisturbed(&outcome)
        } else {
            checkUndisturbed(&outcome, heartRateIsWhole: heartRateIsWhole)
        }
        outcome.problems += fitProblems(saved: saved, pauses: pauses)
        return outcome
    }

    // MARK: - Figures

    private static func load(seconds: Double, weightedPower: Double?) -> Double? {
        TrainingLoad.powerLoad(seconds: seconds, normalizedPower: weightedPower, thresholdWatts: thresholdWatts)
    }

    /// The figures of 1 Hz series, as an imported ride gets them.
    static func figures(power: [Int?], heartRate: [Int?]) -> Figures {
        let watts = power.compactMap { $0 }
        let weighted = RideMetrics.normalizedPower(watts)
        return Figures(
            kilojoules: Double(watts.reduce(0, +)) / 1_000,
            weightedPower: weighted,
            bests: RideBests.bests(power: power, heartRate: heartRate),
            load: load(seconds: Double(power.count), weightedPower: weighted),
            averageHeartRate: RideMetrics.mean(heartRate.compactMap { $0 }),
            decoupling: ActivityAnalysis.decoupling(power: power, heartRate: heartRate)
        )
    }

    /// The figures the app shows for a saved ride: its result and its analysis.
    static func figures(saved: (result: RideResult, recording: RideSamples), segments: [RideSegment]) -> Figures {
        let summary = RideAnalysis.summarize(
            result: saved.result, planned: segments, samples: saved.recording, profile: nil
        )
        return Figures(
            kilojoules: saved.result.kilojoules ?? 0,
            weightedPower: saved.result.normalizedPower,
            bests: summary.bests,
            load: load(seconds: saved.result.durationSeconds, weightedPower: saved.result.normalizedPower),
            averageHeartRate: saved.result.avgHeartRate,
            decoupling: summary.decouplingPercent
        )
    }

    private static func share(_ recorded: Double?, of truth: Double?) -> Double {
        let truth = truth ?? 0
        let recorded = recorded ?? 0
        guard truth > 0 else { return recorded > 0 ? 1 : 0 }
        return abs(recorded - truth) / truth
    }

    // MARK: - Checks

    /// The recording runs a second behind the pedals, so a window can lose its last second:
    /// a few watts and a percent are rounding, anything more is a wrong figure.
    private static func checkUndisturbed(_ outcome: inout Outcome, heartRateIsWhole: Bool) {
        let truth = outcome.truth
        let recorded = outcome.recorded
        outcome.workDeviation = share(recorded.kilojoules, of: truth.kilojoules)
        if abs(recorded.kilojoules - truth.kilojoules) > 0.005 * truth.kilojoules + 1 {
            outcome.problems.append("work \(recorded.kilojoules) kJ, ridden \(truth.kilojoules) kJ")
        }
        outcome.weightedDeviation = share(recorded.weightedPower, of: truth.weightedPower)
        let weighted = truth.weightedPower ?? 0
        let foundWeighted = recorded.weightedPower ?? 0
        if abs(foundWeighted - weighted) > 0.01 * weighted + 2 {
            outcome.problems.append("weighted power \(foundWeighted) W, ridden \(weighted) W")
        }
        if abs((recorded.load ?? 0) - (truth.load ?? 0)) > 0.02 * (truth.load ?? 0) + 1 {
            outcome.problems.append("load \(recorded.load ?? 0), ridden \(truth.load ?? 0)")
        }
        for window in RideBests.windows {
            let best = Double(truth.bests.power(window: window) ?? 0)
            let found = Double(recorded.bests.power(window: window) ?? 0)
            outcome.bestDeviation = max(outcome.bestDeviation, share(found, of: best))
            if abs(found - best) > 0.01 * best + 3 {
                outcome.problems.append("best \(window) s \(found) W, ridden \(best) W")
            }
        }
        guard heartRateIsWhole else { return }
        if let beats = truth.averageHeartRate, let found = recorded.averageHeartRate {
            outcome.heartRateDeviation = abs(found - beats)
            if abs(found - beats) > 2 {
                outcome.problems.append("heart rate \(found), ridden \(beats)")
            }
        }
        if let drift = truth.decoupling, let found = recorded.decoupling {
            outcome.decouplingDeviation = abs(found - drift)
            if abs(found - drift) > 1.5 {
                outcome.problems.append("decoupling \(found) %, ridden \(drift) %")
            }
        }
    }

    /// With pauses and faults the recording can't match second by second (a silent device's last
    /// value stands for three seconds, then the other device takes over), but the work of the
    /// ridden seconds has to be there, and nothing on top of it.
    private static func checkDisturbed(_ outcome: inout Outcome) {
        let truth = outcome.truth.kilojoules
        let recorded = outcome.recorded.kilojoules
        if abs(recorded - truth) > 0.05 * truth + 3 {
            outcome.problems.append("disturbed: work \(recorded) kJ, ridden \(truth) kJ")
        }
        for window in RideBests.windows {
            let best = Double(outcome.truth.bests.power(window: window) ?? 0)
            let found = Double(outcome.recorded.bests.power(window: window) ?? 0)
            // A best can only be lost to a fault, never grow by much.
            if found > 1.1 * best + 10 {
                outcome.problems.append("disturbed: best \(window) s \(found) W, ridden \(best) W")
            }
        }
    }

    /// The saved ride as the FIT file the app shares, read back with the app's own importer:
    /// `pauses` are the pauses on the wall clock, in seconds since the start.
    static func fitProblems(
        saved: (result: RideResult, recording: RideSamples), pauses: [Range<Int>] = []
    ) -> [String] {
        let result = saved.result
        guard let workout = RideFitBuilder.workout(result: result, samples: saved.recording) else {
            return ["FIT: no file for the ride"]
        }
        let data = FitEncoder.encode(workout, timeZone: .gmt)
        guard let parsed = try? ActivityFileReader.read(data, fileName: "ride.fit") else {
            return ["FIT: the file can't be read back"]
        }
        var problems: [String] = []
        if !parsed.sport.isCycling { problems.append("FIT: sport \(parsed.sport)") }
        let wall = result.finishedAt.timeIntervalSince(result.startedAt)
        if abs(parsed.elapsedSeconds - wall) > 1 {
            problems.append("FIT: elapsed \(parsed.elapsedSeconds) s, ride \(wall) s")
        }
        if let moving = parsed.movingSeconds, abs(moving - result.durationSeconds) > 1 {
            problems.append("FIT: timer \(moving) s, ridden \(result.durationSeconds) s")
        }
        guard let series = parsed.seriesData.flatMap({ ActivitySeries(data: $0) }) else {
            return problems + ["FIT: no records"]
        }
        // Second by second what was recorded, in order; FIT's bytes end at 254 rpm and bpm.
        let kept = saved.recording.prefix(Int(result.durationSeconds.rounded()))
        if series.power.compactMap({ $0 }) != kept.power.compactMap({ $0 }) {
            problems.append("FIT: power differs from the recording")
        }
        if series.heartRate.compactMap({ $0 }) != kept.heartRate.compactMap({ $0 }).filter({ $0 < 255 }) {
            problems.append("FIT: heart rate differs from the recording")
        }
        if series.cadence.compactMap({ $0 }) != kept.cadence.compactMap({ $0 }).filter({ $0 < 255 }) {
            problems.append("FIT: cadence differs from the recording")
        }
        if Double(series.count) > wall + 1 {
            problems.append("FIT: records until \(series.count) s, ride \(wall) s")
        }
        // No record sits inside a pause.
        for pause in pauses {
            let inside = pause.filter { second in
                series.power.indices.contains(second)
                    && (series.power[second] != nil || series.heartRate[second] != nil || series.cadence[second] != nil)
            }
            if !inside.isEmpty {
                problems.append("FIT: \(inside.count) records inside the pause at \(pause.lowerBound) s")
            }
        }
        return problems
    }
}

@Suite("RideRecordingReplay")
@MainActor
struct RideRecordingReplayTests {

    @Test("A free plan covers the ride in ten-minute parts")
    func sr_8b27212f_ak_dtxq_freePlan() {
        let plan = RideRecordingReplay.freePlan(seconds: 1_500)
        #expect(plan.map(\.seconds) == [600, 600, 300])
        #expect(plan.allSatisfy { $0.mode == .free })
    }

    @Test("Made-up outdoor rides: the recording's figures are the ride's, the FIT file holds it")
    func sr_8b27212f_ak_dtxq_undisturbed() {
        for seed in UInt64(1)...4 {
            let series = RideReplay.outdoorLike(seed: seed, minutes: 45)
            let outcome = RideRecordingReplay.replay(series, seed: seed, disturbed: false)
            #expect(outcome != nil, "ride \(seed)")
            #expect(outcome?.problems.isEmpty == true, "ride \(seed): \(outcome?.problems ?? [])")
            #expect((outcome?.truth.kilojoules ?? 0) > 100, "ride \(seed)")
            #expect(outcome?.truth.bests.twentyMinutes != nil, "ride \(seed)")
        }
    }

    @Test("Made-up outdoor rides with pauses and faults: nothing invented, pauses stay empty in the FIT file")
    func sr_8b27212f_ak_dtxq_disturbed() {
        var pauses = 0
        for seed in UInt64(1)...4 {
            let series = RideReplay.outdoorLike(seed: seed, minutes: 45)
            let outcome = RideRecordingReplay.replay(series, seed: seed, disturbed: true)
            #expect(outcome != nil, "ride \(seed)")
            #expect(outcome?.problems.isEmpty == true, "ride \(seed): \(outcome?.problems ?? [])")
            pauses += outcome?.pauses ?? 0
        }
        #expect(pauses >= 4)
    }
}
