import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #750: strength athletes with a constant true 1RM, honest but noisy RPE ratings (form
/// ±3.5 %, half points), played through a pause, a deload, a change of rep range and a new start.
/// After every week of each phase, for the running 1RM estimate and its band, the lift light, the
/// focus best and the block review's lift change:
/// - **close or silent:** within a stated tolerance of the truth, or no value;
/// - **stable:** from one week to the next it moves by no more than a stated bound;
/// - **quiet:** no rising or falling verdict beyond a small noise share.
///
/// Replayed on the seeds below and, for robustness, on 200 seeds (numbers in brackets).
@Suite("Assumptions: strength athletes with a known truth")
@MainActor
struct StrengthAssumptionTests {

    static let seeds: [UInt64] = Array(1...8)

    // MARK: - Bounds

    /// Running estimate, established athlete: the form averages out over the filter, which leans
    /// about 0.4 % low (a good day rates fewer reps in reserve as more and counts less).
    /// Replay 1.9 % (2.7 %).
    static let estimateTolerance = 0.03
    /// … for a new athlete, whose estimate rests on a few days. Replay 2.5 % (3.8 %).
    static let newEstimateTolerance = 0.045
    /// Weekly move of the estimate at a constant truth, established. Replay 1.2 % (2.2 %).
    static let estimateStep = 0.025
    /// … new athlete. Replay 1.9 % (3.0 %).
    static let newEstimateStep = 0.03
    /// Focus best above the truth: the estimate's highest state includes its very first, which
    /// is one day's reading (form plus half an RPE step). Replay +3.8 % (+3.8 %), both from a
    /// first day rated 6.5.
    static let bestAbove = 0.045
    /// Weekly rise of the best, established. Replay 0.6 % (0.9 %).
    static let bestStep = 0.01
    /// … new athlete. Replay 1.1 % (2.3 %).
    static let newBestStep = 0.025
    /// Block review lift change at a constant truth. Replay 1.5 % (2.6 %); the old rule (first
    /// and last day's own value) reads up to 7.5 % on these seeds.
    static let blockChangeTolerance = 0.03
    /// Rising or falling lights allowed per athlete (lift) in a phase, and in all of a phase's
    /// evaluations: #745's noise share. Replay with the reference's spread (#750): settled phases
    /// at most 1 per athlete, 0.5 % overall (2.2 %); a new athlete's first eight weeks 0 of 128
    /// (16 of 3 200). Without it the new athlete's were 39 of 128 (578 of 3 200).
    static let quietPerAthlete = 2
    static let quietShare = 0.05
    /// The 80 % band holds the truth in at least this share of evaluations. Replay 100 % (99.6 %).
    static let bandCoverage = 0.8

    // MARK: - Playing a scenario

    /// One athlete's lift: what it logged, its states and its weeks read.
    struct PlayedLift {
        var name: String
        var truth: Double
        var logged: [StrengthAthlete.Logged]
        var states: [OneRepMaxEstimate.State]
        /// The weeks of the phase, preceded by the week before it when there is one.
        var weeks: [LiftWeek]
    }

    static func play(_ scenario: StrengthScenario, seed: UInt64) -> [PlayedLift] {
        let first = max(scenario.phase.lowerBound - 1, 0)
        return StrengthAthlete.lifts.enumerated().map { index, lift in
            let logged = StrengthAthlete.play(
                scenario.plans[index], truth: lift.truth, seed: StrengthAthlete.seed(seed, lift: index)
            )
            let states = OneRepMaxEstimate.states(
                StrengthAthlete.measurements(logged), calendar: AssumptionCalendar.utc
            )
            return PlayedLift(
                name: lift.name, truth: lift.truth, logged: logged, states: states,
                weeks: LiftWeek.read(states, weeks: first..<scenario.phase.upperBound)
            )
        }
    }

    /// What the three invariants found for one scenario over all seeds.
    struct Findings {
        var close: Violations = []
        var stable: Violations = []
        var best: Violations = []
        var moved: Violations = []
        var evaluations = 0
        var covered = 0
        var estimated = 0
        /// Per athlete, its rising or falling lights.
        var movedPerAthlete: [String: Int] = [:]

        /// Whether the lights stayed quiet: within the noise share per athlete and overall.
        var isQuiet: Bool {
            movedPerAthlete.values.allSatisfy { $0 <= StrengthAssumptionTests.quietPerAthlete }
                && Double(moved.count) <= StrengthAssumptionTests.quietShare * Double(max(evaluations, 1))
        }
    }

    static func check(_ scenario: StrengthScenario, isNew: Bool = false) -> Findings {
        let tolerance = isNew ? newEstimateTolerance : estimateTolerance
        let step = isNew ? newEstimateStep : estimateStep
        let bestRise = isNew ? newBestStep : bestStep
        var findings = Findings()
        for seed in seeds {
            for lift in play(scenario, seed: seed) {
                let athlete = "seed \(seed) \(lift.name)"
                var previous: LiftWeek?
                for week in lift.weeks {
                    defer { previous = week }
                    let label = "\(scenario.name), \(athlete), week \(week.week)"
                    if let now = week.current, let before = previous?.current,
                       abs(now.kilograms / before.kilograms - 1) > step {
                        findings.stable.append("\(label): \(before.kilograms) → \(now.kilograms)")
                    }
                    if let best = week.best, let before = previous?.best, best.value / before.value - 1 > bestRise {
                        findings.stable.append("\(label): best \(before.value) → \(best.value)")
                    }
                    guard scenario.phase.contains(week.week) else { continue }
                    if let now = week.current {
                        findings.estimated += 1
                        if abs(now.kilograms / lift.truth - 1) > tolerance {
                            findings.close.append("\(label): \(now.kilograms) for \(lift.truth)")
                        }
                        let band = now.relativeDeviation * OneRepMaxEstimate.bandDeviations
                        if abs(log(lift.truth / now.kilograms)) <= band { findings.covered += 1 }
                    }
                    if let best = week.best,
                       best.value > lift.truth * (1 + bestAbove) || best.value < lift.truth * (1 - tolerance) {
                        findings.best.append("\(label): best \(best.value) for \(lift.truth)")
                    }
                    findings.evaluations += 1
                    if week.light.direction == .rising || week.light.direction == .falling {
                        findings.moved.append("\(label): \(week.light.direction) \(week.light.relativeChange ?? 0)")
                        findings.movedPerAthlete[athlete, default: 0] += 1
                    }
                }
            }
        }
        return findings
    }

    /// Expects every invariant of `findings`.
    func expectInvariants(_ findings: Findings) {
        #expect(findings.evaluations > 0)
        #expect(findings.close.isEmpty, "\(findings.close)")
        #expect(findings.stable.isEmpty, "\(findings.stable)")
        #expect(findings.best.isEmpty, "\(findings.best)")
        #expect(
            Double(findings.covered) >= Self.bandCoverage * Double(findings.estimated),
            "band holds the truth in \(findings.covered) of \(findings.estimated)"
        )
        #expect(findings.isQuiet, "\(findings.moved)")
    }

    // MARK: - Phases

    @Test("Phase 2: five weeks without a lift, then the same strength again")
    func sr_8549a34b_ak_xym5_pause() throws {
        let scenario = StrengthScenario.pause
        expectInvariants(Self.check(scenario))
        let pauseWeeks = scenario.phase.lowerBound..<(scenario.phase.lowerBound + 5)
        for seed in Self.seeds {
            let squat = try #require(Self.play(scenario, seed: seed).first)
            // Without new sets the estimate keeps its centre (by design: what the review confirmed
            // against real data) but says so by its band, which widens every week of the pause …
            let before = try #require(squat.weeks.first?.current)
            var band = before.relativeDeviation
            for week in squat.weeks where pauseWeeks.contains(week.week) {
                let now = try #require(week.current)
                #expect(now.relativeDeviation > band, "seed \(seed) week \(week.week)")
                #expect(now.kilograms == before.kilograms, "seed \(seed) week \(week.week)")
                band = now.relativeDeviation
            }
            // … from about 2.1 % (one deviation) before the pause to about 3.2 % at its end: replay
            // at least 1.47 times. After resuming, `check` holds the centre to the tolerance again
            // (replay 1.5 %, 2.6 % on 200 seeds).
            #expect(band >= 1.4 * before.relativeDeviation, "seed \(seed): \(before.relativeDeviation) → \(band)")
        }
    }

    @Test("Phase 3: a deload week (3 reps at RPE 6–6.5) inside a normal block")
    func sr_8549a34b_ak_xym5_deload() throws {
        let scenario = StrengthScenario.deload
        expectInvariants(Self.check(scenario))
        try expectBlockReviews(scenario)
    }

    @Test("Phase 4: a block capped at RPE 8 with 6–8 reps after a block of heavy triples")
    func sr_8549a34b_ak_xym5_cappedAfterTriples() throws {
        let scenario = StrengthScenario.cappedAfterTriples
        expectInvariants(Self.check(scenario))
        try expectBlockReviews(scenario)
    }

    @Test("Phase 6: a new athlete, from three weeks of data until the lift is older than the window")
    func sr_8549a34b_ak_xym5_newAthlete() {
        // From the third week the light has three days spanning two weeks. A lift younger than the
        // window is measured against its first state, a single day's reading (about 5.6 %
        // deviation): before the reference's spread counted (#750), the day form alone turned 39 of
        // these 128 verdicts rising or falling (578 of 3 200 on 200 seeds); now none (16).
        expectInvariants(Self.check(.newAthlete, isNew: true))
    }

    // MARK: - Block review

    /// The block review's lift change of every reviewed block, through the models the app reads.
    func expectBlockReviews(_ scenario: StrengthScenario) throws {
        let calendar = AssumptionCalendar.utc
        for seed in Self.seeds {
            let played = Self.play(scenario, seed: seed)
            let container = try TestSchema.makeContainer()
            let built = StrengthModels.build(
                played.map { (name: $0.name, logged: $0.logged) }, scenario: scenario, in: container
            )
            for (index, lift) in built.lifts.enumerated() {
                // The models give the same estimate as the measurements fed to the pure filter.
                #expect(OneRepMaxEstimate.states(for: lift, calendar: calendar) == played[index].states)
            }
            for block in built.reviewed {
                let review = BlockReview.review(
                    of: block, blocks: built.blocks, allMetrics: built.lifts, snapshots: [], profile: nil,
                    calendar: calendar
                )
                #expect(review.lifts.count == built.lifts.count)
                for lift in review.lifts {
                    let label = "\(scenario.name), seed \(seed), \(block.name), \(lift.name)"
                    let change = try #require(lift.relativeChange, "\(label)")
                    #expect(abs(change) <= Self.blockChangeTolerance, "\(label): \(change)")
                    #expect((lift.startBand ?? 0) > 0 && (lift.endBand ?? 0) > 0, "\(label)")
                }
            }
        }
    }
}

/// The logged sets of a strength scenario as the app stores them: one block per reviewed range
/// of weeks, one lead-in block for the weeks before, a cycle per week and a day per session.
@MainActor
struct StrengthModels {
    var lifts: [Exercise]
    var blocks: [TrainingBlock]
    var reviewed: [TrainingBlock]

    static func build(
        _ played: [(name: String, logged: [StrengthAthlete.Logged])], scenario: StrengthScenario,
        in container: ModelContainer
    ) -> StrengthModels {
        let context = container.mainContext
        let profile = AthleteProfile()
        profile.name = "Athlete"
        context.insert(profile)
        let lifts = played.map { entry -> Exercise in
            let lift = Exercise()
            lift.name = entry.name
            lift.kind = .mainLift
            lift.target = .reps
            lift.load = .loaded
            lift.profile = profile
            context.insert(lift)
            return lift
        }
        var ranges = scenario.reviewed
        if let first = ranges.first?.lowerBound, first > 0 { ranges.insert(0..<first, at: 0) }
        if ranges.isEmpty { ranges = [0..<(scenario.phase.upperBound)] }
        var blocks: [TrainingBlock] = []
        var reviewed: [TrainingBlock] = []
        for range in ranges {
            let block = TrainingBlock()
            block.profile = profile
            block.name = scenario.reviewed.contains(range) ? "Block from week \(range.lowerBound)" : "Lead-in"
            context.insert(block)
            for week in range {
                let cycle = TrainingCycle()
                cycle.block = block
                cycle.isRoot = week == range.lowerBound
                cycle.name = "W\(week - range.lowerBound + 1)"
                cycle.sortOrder = week - range.lowerBound
                context.insert(cycle)
                let days = Set(played.flatMap { $0.logged.map(\.day) }).filter { $0 / 7 == week }.sorted()
                for dayNumber in days {
                    addDay(dayNumber, cycle: cycle, lifts: lifts, played: played, context: context)
                }
            }
            blocks.append(block)
            if scenario.reviewed.contains(range) { reviewed.append(block) }
        }
        return StrengthModels(lifts: lifts, blocks: blocks, reviewed: reviewed)
    }

    private static func addDay(
        _ dayNumber: Int, cycle: TrainingCycle, lifts: [Exercise],
        played: [(name: String, logged: [StrengthAthlete.Logged])], context: ModelContext
    ) {
        let day = TrainingDay()
        day.date = StrengthAthlete.date(dayNumber)
        day.cycle = cycle
        day.status = .completed
        context.insert(day)
        for (order, lift) in lifts.enumerated() {
            guard let logged = played[order].logged.first(where: { $0.day == dayNumber }) else { continue }
            let slot = PlannedExercise()
            slot.exercise = lift
            slot.sortOrder = order
            slot.plannedSets = 1
            slot.plannedReps = logged.reps
            slot.targetRPE = logged.rpe
            slot.day = day
            context.insert(slot)
            let set = LoggedSet()
            set.setIndex = 0
            set.reps = logged.reps
            set.weight = logged.weight
            set.rpe = logged.rpe
            set.completedAt = day.date.addingTimeInterval(Double(order) * 180)
            set.exercise = slot
            context.insert(set)
        }
    }
}
