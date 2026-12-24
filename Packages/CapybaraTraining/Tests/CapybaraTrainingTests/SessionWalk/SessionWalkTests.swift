import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Plays every short sequence of actions through a strength or ride session (start, log, change a
/// set, switch day, leave, kill the app, come back, finish …) and checks after each step the
/// rules listed on `SessionWalkRunner`. Two ways in, both repeatable:
///
/// - **Breadth first**: from the fresh week, every action the app offers, then every action
///   after each of those, and so on. A state the walk has seen before (`signature()`) isn't
///   explored again, so the steps go to new situations. A finding's path is a shortest one.
/// - **Random walks**: long sequences from a fixed seed, for what lies deeper than the breadth
///   reaches. A finding's path is shrunk to the actions it needs.
///
/// A finding names its rule and the actions that lead to it, e.g.
/// `others-time-kept: … after: open A → Start training → back → open R → Start ride`.
///
/// The budgets keep an everyday run short. For a deep run, `CAPY_WALK_STEPS` raises the
/// breadth-first budget (1 500 steps per test) and `CAPY_WALK_WALKS` the number of random walks
/// (120 of 60 actions); `CAPY_WALK_SEED` picks another seed. After a change to the session or
/// stopwatch code a deep run is worth its minutes:
/// `CAPY_WALK_STEPS=20000 CAPY_WALK_WALKS=2000 swift test --filter SessionWalk`.
@Suite("Session walk", .serialized)
@MainActor
struct SessionWalkTests {
    typealias DayKey = SessionWalkWorld.DayKey

    @Test("Two strength days: every short sequence keeps the rules")
    func sr_8951dff8_ak_t5nv_strengthDays() throws {
        let lab = try Lab()
        defer { lab.close() }
        let coverage = lab.explore([.strengthA, .strengthB], budget: Lab.stepBudget)
        lab.report("two strength days", coverage: coverage)
    }

    @Test("Two rides: every short sequence keeps the rules")
    func sr_8951dff8_ak_t5nv_rides() throws {
        let lab = try Lab()
        defer { lab.close() }
        let coverage = lab.explore([.ride, .ride2], budget: Lab.stepBudget)
        lab.report("two rides", coverage: coverage)
    }

    @Test("A strength day and a ride: every short sequence keeps the rules")
    func sr_8951dff8_ak_t5nv_strengthAndRide() throws {
        let lab = try Lab()
        defer { lab.close() }
        let coverage = lab.explore([.strengthA, .ride], budget: Lab.stepBudget)
        lab.report("a strength day and a ride", coverage: coverage)
    }

    @Test("Random long sequences across the whole week keep the rules")
    func sr_8951dff8_ak_t5nv_randomWalks() throws {
        let lab = try Lab()
        defer { lab.close() }
        lab.walkRandomly([.strengthA, .ride], walks: Lab.walkCount / 2, length: 60, seed: Lab.seed)
        lab.walkRandomly(DayKey.allCases, walks: Lab.walkCount / 2, length: 60, seed: Lab.seed &+ 1)
        lab.report("random walks", coverage: nil)
    }

    /// The sequences the walk found a broken rule with, each fixed since. They are replayed in
    /// full on every run, whatever the budgets above reach.
    @Test("The sequences that once broke a rule keep the rules")
    func sr_8951dff8_ak_t5nv_foundSequences() throws {
        let lab = try Lab()
        defer { lab.close() }
        let long = SessionWalkAction.wait(SessionWalkAction.longWait)
        // A set logged on a skipped strength day left the stopwatch with a skipped day.
        lab.play([.todaySkip(.strengthA), .open(.strengthA), .logNext], days: [.strengthA, .strengthB])
        lab.play([.todaySkip(.strengthA), .open(.strengthA), .logLast], days: [.strengthA, .ride])
        // A ride skipped while under way kept the stopwatch, its timeline and its recording.
        lab.play([.open(.ride), .startRide, .leave, .todaySkip(.ride)], days: [.ride, .ride2])
        lab.play([.open(.ride), .startRide, .leave, .menuSkipRide(.ride)], days: [.ride, .ride2])
        // A ride logged by hand while under way left its recording file behind. Since issue #1112
        // "Log ride" isn't offered while a ride is under way, so that sequence can't be played
        // any more (`sr_4a61786b_ak_f4fv_logRideWaitsUntilTheRideLetsGo`).
        // A ride taking the stopwatch from a strength day discarded that day's time.
        lab.play(
            [.open(.strengthA), .start, long, .leave, .open(.ride), .startRide], days: [.strengthA, .ride]
        )
        // A first set reopened before the app was ended left its marker later than the stopwatch.
        lab.play([.open(.strengthA), .start, .logNext, .reopenSet, .kill], days: [.strengthA, .ride])
        // The same marker with the screen left open: the idle cap paused before it.
        lab.play([.open(.strengthA), .logNext, .logNext, .reopenSet, long], days: [.strengthA, .strengthB])
        // A set reopened on a skipped day lost its values with the screen or the app.
        lab.play(
            [.open(.strengthA), .logNext, .skipDay, .open(.strengthA), .reopenSet, .leave],
            days: [.strengthA, .strengthB]
        )
        lab.play(
            [.open(.strengthA), .logLast, .skipDay, .open(.strengthA), .reopenSet, .kill],
            days: [.strengthA, .ride]
        )
        // Another ride's screen left a ride picked up at launch running without screen or devices.
        lab.play([.open(.ride), .startRide, .kill, .pedal, .open(.ride2)], days: [.ride, .ride2])
        // Decided, not a finding: a ride resumed past its plan's end stops where it was resumed.
        lab.play([.open(.ride), .startRide, long, .togglePause, .skipSegment], days: [.ride, .ride2])
        lab.play([.open(.ride), .startRide, long, .togglePause, long], days: [.ride, .ride2])
        lab.report("found sequences", coverage: nil)
    }
}

// MARK: - The lab

extension SessionWalkTests {

    struct Finding {
        var message: String
        var path: [SessionWalkAction]
    }

    struct Coverage {
        var states: Int
        var depth: Int
        /// Every reachable state was explored: there is nothing deeper to find.
        var isComplete: Bool
    }

    /// One store and one defaults suite for a whole test; every sequence starts from a world that
    /// wipes and seeds them again.
    final class Lab {
        static var stepBudget: Int { number("CAPY_WALK_STEPS") ?? 1_500 }
        static var walkCount: Int { number("CAPY_WALK_WALKS") ?? 120 }
        static var seed: UInt64 { number("CAPY_WALK_SEED").map { UInt64($0) } ?? 20_261_125 }

        private static func number(_ name: String) -> Int? {
            ProcessInfo.processInfo.environment[name].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        }

        let container: ModelContainer
        private let suiteName: String
        private let defaults: UserDefaults
        /// Every action played, replays included.
        private(set) var steps = 0
        /// One finding per rule and kind of action: the first, which breadth first is a shortest.
        private(set) var findings: [String: Finding] = [:]

        init() throws {
            container = try TestSchema.makeContainer()
            suiteName = "SessionWalk-\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suiteName))
        }

        func close() {
            defaults.removePersistentDomain(forName: suiteName)
        }

        private func freshRunner(_ days: [DayKey]) -> SessionWalkRunner {
            SessionWalkRunner(world: SessionWalkWorld(container: container, defaults: defaults, days: days))
        }

        /// A fresh world with `path` played into it, or nil when the app doesn't offer one of its
        /// actions at that point.
        private func replay(_ path: [SessionWalkAction], days: [DayKey]) -> SessionWalkRunner? {
            let runner = freshRunner(days)
            for action in path {
                guard runner.world.enabledActions().contains(action) else { return nil }
                runner.perform(action, checking: false)
                steps += 1
            }
            return runner
        }

        /// Plays one fixed sequence with every rule checked after every step.
        func play(_ path: [SessionWalkAction], days: [DayKey]) {
            let runner = freshRunner(days)
            for (index, action) in path.enumerated() {
                let played = Array(path.prefix(index + 1))
                guard runner.world.enabledActions().contains(action) else {
                    let text = played.map(\.description).joined(separator: " → ")
                    Issue.record("The app no longer offers the last action of: \(text)")
                    return
                }
                let problems = runner.perform(action)
                steps += 1
                guard problems.isEmpty else {
                    record(problems, path: played, days: days, shrinking: false)
                    return
                }
            }
        }

        // MARK: Breadth first

        func explore(_ days: [DayKey], budget: Int) -> Coverage {
            let limit = steps + budget
            let start = freshRunner(days)
            var seen: Set<String> = [start.world.signature()]
            var queue: [(path: [SessionWalkAction], actions: [SessionWalkAction])] = [
                ([], start.world.enabledActions())
            ]
            var head = 0
            var depth = 0
            var ranOut = false
            while head < queue.count, !ranOut {
                let node = queue[head]
                head += 1
                for action in node.actions {
                    guard steps < limit else {
                        ranOut = true
                        break
                    }
                    guard let runner = replay(node.path, days: days) else { continue }
                    let problems = runner.perform(action)
                    steps += 1
                    let path = node.path + [action]
                    // A broken state isn't explored further: what follows would only repeat it.
                    guard problems.isEmpty else {
                        record(problems, path: path, days: days, shrinking: false)
                        continue
                    }
                    guard seen.insert(runner.world.signature()).inserted else { continue }
                    depth = max(depth, path.count)
                    queue.append((path, runner.world.enabledActions()))
                }
            }
            return Coverage(states: seen.count, depth: depth, isComplete: !ranOut)
        }

        // MARK: Random walks

        func walkRandomly(_ days: [DayKey], walks: Int, length: Int, seed: UInt64) {
            var generator = SplitMix64(state: seed)
            for _ in 0..<max(walks, 1) {
                let runner = freshRunner(days)
                var path: [SessionWalkAction] = []
                for _ in 0..<length {
                    let actions = runner.world.enabledActions()
                    guard !actions.isEmpty else { break }
                    let action = actions[Int(generator.next() % UInt64(actions.count))]
                    let problems = runner.perform(action)
                    steps += 1
                    path.append(action)
                    if !problems.isEmpty {
                        record(problems, path: path, days: days, shrinking: true)
                        break
                    }
                }
            }
        }

        // MARK: Findings

        private static func rule(of problem: String) -> String {
            String(problem.prefix { $0 != ":" })
        }

        private func record(_ problems: [String], path: [SessionWalkAction], days: [DayKey], shrinking: Bool) {
            guard let last = path.last else { return }
            for problem in problems {
                let rule = Self.rule(of: problem)
                let key = "\(rule) | \(last.kind)"
                if let known = findings[key], known.path.count <= path.count { continue }
                var finding = Finding(message: problem, path: path)
                if shrinking { finding = shrunk(finding, rule: rule, days: days) }
                if let known = findings[key], known.path.count <= finding.path.count { continue }
                findings[key] = finding
            }
        }

        /// Drops every action the finding doesn't need (its last one stays).
        private func shrunk(_ finding: Finding, rule: String, days: [DayKey]) -> Finding {
            var best = finding
            var index = best.path.count - 2
            while index >= 0 {
                var candidate = best.path
                candidate.remove(at: index)
                if let message = breaks(rule, path: candidate, days: days) {
                    best = Finding(message: message, path: candidate)
                }
                index -= 1
            }
            return best
        }

        /// The rule's message when `path`'s last action breaks it, else nil.
        private func breaks(_ rule: String, path: [SessionWalkAction], days: [DayKey]) -> String? {
            guard let last = path.last, let runner = replay(Array(path.dropLast()), days: days),
                  runner.world.enabledActions().contains(last) else { return nil }
            let problems = runner.perform(last)
            steps += 1
            return problems.first { Self.rule(of: $0) == rule }
        }

        func report(_ title: String, coverage: Coverage?) {
            var line = "Session walk, \(title): \(steps) steps"
            if let coverage {
                line += ", \(coverage.states) states, up to \(coverage.depth) actions deep"
                line += coverage.isComplete ? ", every reachable state seen" : ", budget used up"
            }
            line += ", \(findings.count) finding(s)"
            print(line)
            for key in findings.keys.sorted() {
                guard let finding = findings[key] else { continue }
                let path = finding.path.map(\.description).joined(separator: " → ")
                Issue.record("\(finding.message)\n    after: \(path)")
            }
        }
    }

    /// A small repeatable random number generator (SplitMix64).
    struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }
}
