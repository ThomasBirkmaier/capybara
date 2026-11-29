import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #750: riders with a constant FTP, MAP, LTHR and maximum heart rate (`RideAthlete`),
/// played through an easy phase after a hard one, a winter without an all-out effort across the
/// year change, and a new start. After every week, for the timeline's FTP, MAP, LTHR and maximum
/// heart rate of the day, the LTHR learned from hard rides and the running FTP estimate with its
/// floor:
/// - **close or silent:** within a stated tolerance of the truth, or not estimated (borrowed or
///   none); the floor of the running estimate is a lower bound and may only not lie above;
/// - **stable:** from one week to the next an estimate moves by no more than a stated bound.
/// No bike figure gives a rising or falling verdict from these inputs, so "quiet" is the strength
/// suite's. For phases 1 and 5 the old rules, re-implemented in `RideWeek`, break the bounds.
///
/// Replayed on the seeds below and, for robustness, on 50 seeds (numbers in brackets).
@Suite("Assumptions: riders with a known truth")
@MainActor
struct RideAssumptionTests {

    static let seeds: [UInt64] = Array(1...5)

    // MARK: - Bounds

    /// One value of the timeline with its truth and bounds.
    struct Bound {
        var name: String
        var value: PowerProfile.Value
        var truth: Double
        /// Close: the estimate within this share of the truth.
        var tolerance: Double
        /// Stable: the weekly move at most this share.
        var step: Double
    }

    static let bounds: [Bound] = [
        // A hard ride's 20 minutes reach 100–105 % of FTP ÷ 0.95, so the best of them is up to 5 %
        // high; after 90 days the figure fades by 0.5 % a week by design. Replay 4.8 % (4.8 %);
        // a better hard ride lifts it by up to 4 % in a week (4.8 %).
        Bound(name: "FTP", value: .threshold, truth: RideAthlete.ftp, tolerance: 0.06, step: 0.05),
        // A hard ride's 5 minutes reach 96–100 % of the MAP, less the fade. Replay 4.5 % (4.8 %),
        // weekly 1.4 % (3.3 %).
        Bound(name: "MAP", value: .map, truth: RideAthlete.map, tolerance: 0.06, step: 0.04),
        // 95 % of the hardest 20-minute heart rate: LTHR ÷ 0.95 shifted by up to 2 bpm. Replay
        // 1.2 % (1.2 %), weekly 1.2 % (2.4 %).
        Bound(name: "LTHR", value: .thresholdHeartRate, truth: RideAthlete.thresholdHeartRate, tolerance: 0.03,
              step: 0.03),
        // The held maximum of a hard ride is 97–100 % of the true one. Replay 2.1 % (2.6 %), weekly
        // 1.6 % (2.7 %).
        Bound(name: "max heart rate", value: .maxHeartRate, truth: RideAthlete.maxHeartRate, tolerance: 0.04,
              step: 0.03)
    ]
    /// The LTHR the running estimate learns from hard rides: as the timeline's LTHR.
    static let learnedTolerance = 0.03
    static let learnedStep = 0.03
    /// The running FTP estimate with a heart-rate line: the line read at the learned LTHR (up to
    /// 2 bpm, 5 W, high) or the floor above it (up to 5 % high, as the FTP). Replay 4.8 % (4.8 %);
    /// the line alone 3.2 % (3.3 %). Weekly 3.5 % (4.2 %).
    static let runningTolerance = 0.06
    static let runningStep = 0.05
    /// The floor may lie below the truth by any amount, above it only as the FTP may.
    static let floorAbove = 0.06

    // MARK: - Checking a scenario

    /// Per estimator, what broke its bounds over all seeds.
    static func check(_ scenario: RideScenario) -> [String: Violations] {
        var found: [String: Violations] = [:]
        for name in bounds.map(\.name) + ["learned LTHR", "running FTP", "floor"] { found[name] = [] }
        for seed in seeds {
            var previous: RideWeek?
            for week in RideWeek.read(scenario, seed: seed) {
                defer { previous = week }
                let label = "\(scenario.name), seed \(seed), week \(week.week)"
                for bound in bounds {
                    guard let amount = estimated(bound.value, in: week) else { continue }
                    if abs(Double(amount) / bound.truth - 1) > bound.tolerance {
                        found[bound.name, default: []].append("\(label): \(amount) for \(bound.truth)")
                    }
                    if let before = previous.flatMap({ estimated(bound.value, in: $0) }),
                       abs(Double(amount) / Double(before) - 1) > bound.step {
                        found[bound.name, default: []].append("\(label): \(before) → \(amount)")
                    }
                }
                if let learned = week.learned {
                    if abs(Double(learned) / RideAthlete.thresholdHeartRate - 1) > learnedTolerance {
                        found["learned LTHR", default: []].append("\(label): \(learned)")
                    }
                    if let before = previous?.learned, abs(Double(learned) / Double(before) - 1) > learnedStep {
                        found["learned LTHR", default: []].append("\(label): \(before) → \(learned)")
                    }
                }
                checkRunning(week, previous: previous, label: label, into: &found)
            }
        }
        return found
    }

    /// The amount of `value` when the timeline estimated it; nil when borrowed or missing.
    static func estimated(_ value: PowerProfile.Value, in week: RideWeek) -> Int? {
        guard let amount = week.profile.profile.value(value), !week.profile.isBorrowed(value) else { return nil }
        return amount
    }

    static func checkRunning(
        _ week: RideWeek, previous: RideWeek?, label: String, into found: inout [String: Violations]
    ) {
        guard let running = week.running else { return }
        if let floor = running.floorWatts, Double(floor) > RideAthlete.ftp * (1 + floorAbove) {
            found["floor", default: []].append("\(label): floor \(floor)")
        }
        guard running.fromHeartRate != nil else {
            // Without a counted line the estimate is the floor itself: a lower bound, not a claim.
            if running.watts != running.floorWatts {
                found["running FTP", default: []].append("\(label): \(running.watts) without line or floor")
            }
            return
        }
        if abs(Double(running.watts) / RideAthlete.ftp - 1) > runningTolerance {
            found["running FTP", default: []].append("\(label): \(running.watts)")
        }
        if let before = previous?.running, before.fromHeartRate != nil,
           abs(Double(running.watts) / Double(before.watts) - 1) > runningStep {
            found["running FTP", default: []].append("\(label): \(before.watts) → \(running.watts)")
        }
    }

    func expectClean(_ found: [String: Violations], except known: [String: String] = [:]) {
        for (name, violations) in found.sorted(by: { $0.key < $1.key }) {
            if let limit = known[name] {
                withKnownIssue(Comment(rawValue: limit)) {
                    #expect(violations.isEmpty, "\(name): \(violations)")
                }
            } else {
                #expect(violations.isEmpty, "\(name): \(violations)")
            }
        }
    }

    // MARK: - Phases

    @Test("Phase 1: fourteen weeks of only easy rides after a hard phase")
    func sr_a79c4d45_ak_mvww_easyAfterHard() {
        let scenario = RideScenario.easyAfterHard
        expectClean(Self.check(scenario))
        for seed in Self.seeds {
            let weeks = RideWeek.read(scenario, seed: seed)
            // The estimate is there all through the easy phase, not silent.
            #expect(weeks.dropFirst().allSatisfy { Self.estimated(.threshold, in: $0) != nil })
            // The old rule (95 % of the best 20 minutes of the last 90 days) falls to 95 % of an easy
            // ride once the hard phase has left its window, about 71 % of the FTP (replay: weeks 20
            // and 21 on every seed).
            let old = weeks.filter { week in
                week.oldThreshold.map { Double($0) < RideAthlete.ftp * (1 - 0.06) } ?? false
            }
            #expect(!old.isEmpty, "seed \(seed): the old rule kept the FTP")
            // The running estimate's floor is that old rule and falls with it, by design; the line
            // read at the learned LTHR keeps the estimate close (checked above).
            #expect(old.allSatisfy { $0.running?.floorWatts == $0.oldThreshold }, "seed \(seed)")
        }
    }

    @Test("Phase 5: no all-out effort from December to March, across the year change")
    func sr_a79c4d45_ak_mvww_yearChange() {
        let scenario = RideScenario.yearChange
        expectClean(Self.check(scenario))
        for seed in Self.seeds {
            let weeks = RideWeek.read(scenario, seed: seed)
            // The old FTP rule falls in March (replay: the last five weeks on every seed) …
            #expect(weeks.contains { week in
                week.oldThreshold.map { Double($0) < RideAthlete.ftp * (1 - 0.06) } ?? false
            }, "seed \(seed): the old FTP rule held")
            // … and the old maximum heart rate (the calendar year's) restarts in January at an easy
            // ride's held maximum, about 163 bpm (replay: every week from January on, 13 per seed).
            let january = weeks.filter { week in
                week.oldMaxHeartRate.map { Double($0) < RideAthlete.maxHeartRate * (1 - 0.04) } ?? false
            }
            #expect(january.count >= 10, "seed \(seed): \(january.count) weeks")
            #expect(january.allSatisfy { Self.estimated(.maxHeartRate, in: $0) != nil })
        }
    }

    @Test("Phase 6: a new athlete with three weeks and six rides, two of them hard")
    func sr_a79c4d45_ak_mvww_newAthlete() {
        expectClean(Self.check(.newAthlete(hard: true)))
    }

    @Test("Phase 6: a new athlete whose six rides are all easy")
    func sr_a79c4d45_ak_mvww_newAthleteEasyRidesOnly() {
        // Every estimate from best efforts assumes an all-out effort in its window: with only easy
        // rides the FTP is 95 % of the best easy 20 minutes (about 70 % of the truth), the MAP an easy
        // ride's 5 minutes, the maximum heart rate an easy ride's held one (about 163 bpm), and the
        // best easy ride reaches 95 % of that FTP, so it counts as hard and teaches an LTHR of
        // 129–137 bpm, at which the running estimate reads the line (172–178 W in week 3). The
        // timeline's own LTHR stays silent only because that lies below 85 % of the estimated
        // maximum (about 139 bpm): a margin of a few beats. Replay: FTP 31 %, MAP 31 %, maximum heart
        // rate 14 % low.
        let limit = "#750: estimates from best efforts assume an all-out effort; a new rider with only easy rides"
        expectClean(
            Self.check(.newAthlete(hard: false)),
            except: ["FTP": limit, "MAP": limit, "max heart rate": limit, "learned LTHR": limit, "running FTP": limit]
        )
    }
}
