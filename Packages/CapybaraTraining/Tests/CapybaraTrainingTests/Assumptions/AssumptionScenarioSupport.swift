import Foundation
@testable import CapybaraTraining

// Issue #750: athletes with a known truth, played through the estimating engines. The truth stays
// constant within a scenario and only the behaviour changes (easy phases, pauses, deloads, a new
// athlete), so every estimate has a right answer to be checked against. The scenarios and every
// bound in the tests were replayed in Python with the same generator and rules before they were
// written down; the numbers next to each bound come from that replay.

nonisolated extension SimulationRandom {
    /// Uniform in [0, 1), from the top 53 bits, as the replay reads it.
    mutating func unit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    /// Uniform in [lower, upper).
    mutating func uniform(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * unit()
    }
}

/// UTC, so a week is always seven days of 86 400 s and a year begins at midnight UTC.
enum AssumptionCalendar {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()
}

/// One finding against an invariant, kept as text so a failing expectation lists all of them.
typealias Violations = [String]

// MARK: - Strength

/// A strength athlete whose true 1RM per lift never changes. Each session has one top set per lift;
/// its weight comes from the true 1RM and the planned reps and RPE (rounded to 2.5 kg), and its felt
/// RPE is the half point at which `RPETable` implies the true 1RM × that day's form. The ratings are
/// honest, but noisy by the form and the half-point steps.
enum StrengthAthlete {
    /// The day's form: true 1RM × (1 ± this), uniform.
    static let formSpread = 0.035
    /// The lifts, each with its true 1RM.
    static let lifts: [(name: String, truth: Double)] = [("Squat", 140), ("Bench Press", 100)]
    static let plateStep = 2.5

    /// One planned top set.
    struct Planned: Equatable {
        var day: Int
        var reps: Int
        var rpe: Double
    }

    /// One logged top set.
    struct Logged: Equatable {
        var day: Int
        var weight: Double
        var reps: Int
        var rpe: Double
    }

    /// Noon UTC of the `day`th day after the epoch.
    static func date(_ day: Int) -> Date {
        Date(timeIntervalSince1970: Double(day) * 86_400 + 12 * 3_600)
    }

    /// The end of a week (its seventh day): when the invariants are read.
    static func endOfWeek(_ week: Int) -> Date { date(7 * week + 6) }

    /// The half point from 6 to 10 at which `weight` × `reps` implies `implied` most closely.
    static func feltRPE(weight: Double, reps: Int, implied: Double) -> Double {
        var best = Double.infinity
        var felt = RPETable.minRPE
        for step in 0...8 {
            let rpe = RPETable.minRPE + 0.5 * Double(step)
            let miss = abs(log(weight / RPETable.fraction(reps: reps, rpe: rpe)) - log(implied))
            if miss < best - 1e-12 {
                best = miss
                felt = rpe
            }
        }
        return felt
    }

    /// What the athlete with `truth` logs for `plan`; one draw of the form per set.
    static func play(_ plan: [Planned], truth: Double, seed: UInt64) -> [Logged] {
        var random = SimulationRandom(seed: seed)
        return plan.map { set in
            let planned = truth * RPETable.fraction(reps: set.reps, rpe: set.rpe)
            let weight = WeightSuggestion.rounded(planned, to: plateStep)
            let form = 1 + formSpread * (2 * random.unit() - 1)
            let rpe = feltRPE(weight: weight, reps: set.reps, implied: truth * form)
            return Logged(day: set.day, weight: weight, reps: set.reps, rpe: rpe)
        }
    }

    /// The seed of one lift of one athlete.
    static func seed(_ seed: UInt64, lift index: Int) -> UInt64 { seed &* 31 &+ UInt64(index) }

    static func measurements(_ sets: [Logged]) -> [OneRepMaxEstimate.Measurement] {
        sets.map { .init(date: date($0.day), weight: $0.weight, reps: $0.reps, rpe: $0.rpe) }
    }
}

/// A strength scenario: per lift the planned top sets, the weeks the phase covers and the blocks
/// whose review is checked.
struct StrengthScenario {
    var name: String
    /// Per lift of `StrengthAthlete.lifts`.
    var plans: [[StrengthAthlete.Planned]]
    /// The weeks the invariants are read in.
    var phase: Range<Int>
    /// The blocks (as week ranges) that are reviewed; every other trained week sits in a lead-in block.
    var reviewed: [Range<Int>] = []

    /// Weeks of normal training (5 @ RPE 8 twice a week) before the behaviour changes: an
    /// established athlete whose estimate already rests on more than the window's six weeks.
    static let leadIn = 8

    /// Reps at a planned RPE.
    typealias Session = (reps: Int, rpe: Double)

    /// Twice a week (days 0 and 3) per lift what `session(week, index, lift)` plans; nil plans nothing.
    static func plans(
        weeks: Range<Int>, _ session: (_ week: Int, _ index: Int, _ lift: Int) -> Session?
    ) -> [[StrengthAthlete.Planned]] {
        var result: [[StrengthAthlete.Planned]] = []
        for lift in StrengthAthlete.lifts.indices {
            var plan: [StrengthAthlete.Planned] = []
            for week in weeks {
                for (index, offset) in [0, 3].enumerated() {
                    guard let planned = session(week, index, lift) else { continue }
                    plan.append(
                        StrengthAthlete.Planned(day: 7 * week + offset, reps: planned.reps, rpe: planned.rpe)
                    )
                }
            }
            result.append(plan)
        }
        return result
    }

    /// Phase 2: five weeks without the squat (the bench goes on), then eight weeks of it again.
    static let pause = StrengthScenario(
        name: "pause",
        plans: plans(weeks: 0..<(leadIn + 13)) { (week, _, lift) -> Session? in
            if lift == 0 && (leadIn..<(leadIn + 5)).contains(week) { return nil }
            return (reps: 5, rpe: 8)
        },
        phase: leadIn..<(leadIn + 13)
    )

    /// Phase 3: a block of nine weeks whose fifth is a deload (3 reps at RPE 6 and 6.5).
    static let deload = StrengthScenario(
        name: "deload",
        plans: plans(weeks: 0..<(leadIn + 9)) { (week, index, _) -> Session? in
            if week == leadIn + 4 { return (reps: 3, rpe: index == 0 ? 6 : 6.5) }
            return (reps: 5, rpe: 8)
        },
        phase: leadIn..<(leadIn + 9),
        reviewed: [leadIn..<(leadIn + 9)]
    )

    /// Phase 4: six weeks of heavy triples (3 @ 8.5 and 9), then six weeks capped at RPE 8 with
    /// 6, 7 and 8 reps in turn (at RPE 7.5 and 8).
    static let cappedAfterTriples = StrengthScenario(
        name: "capped after triples",
        plans: plans(weeks: 0..<(leadIn + 12)) { (week, index, _) -> Session? in
            if week < leadIn { return (reps: 5, rpe: 8) }
            if week < leadIn + 6 { return (reps: 3, rpe: index == 0 ? 8.5 : 9) }
            let session = (week - leadIn - 6) * 2 + index
            return (reps: [6, 7, 8][session % 3], rpe: index == 0 ? 7.5 : 8)
        },
        phase: leadIn..<(leadIn + 12),
        reviewed: [leadIn..<(leadIn + 6), (leadIn + 6)..<(leadIn + 12)]
    )

    /// Phase 6: a new athlete, 5 @ RPE 8 twice a week and nothing before. Each week is read from
    /// the sets up to it, so the first three weeks are those of an athlete with three weeks of data;
    /// the phase goes on to the eighth, while the lifts are still younger than the light's window.
    static let newAthlete = StrengthScenario(
        name: "new athlete",
        plans: plans(weeks: 0..<8) { (_, _, _) -> Session? in (reps: 5, rpe: 8) },
        phase: 0..<8
    )
}

/// What the strength estimators show at the end of one week.
struct LiftWeek {
    var week: Int
    var current: OneRepMaxEstimate.Current?
    var light: ProgressTrend.Trend
    var best: FocusStanding.Mark?

    /// The running estimate, the lift light and the focus best at the end of each of `weeks`.
    static func read(_ states: [OneRepMaxEstimate.State], weeks: Range<Int>) -> [LiftWeek] {
        let calendar = AssumptionCalendar.utc
        return weeks.map { week in
            let now = StrengthAthlete.endOfWeek(week)
            return LiftWeek(
                week: week,
                current: OneRepMaxEstimate.current(states, now: now, calendar: calendar),
                light: ProgressTrend.liftTrend(states, now: now, calendar: calendar),
                best: FocusStanding.Estimate.highest(of: states, now: now, calendar: calendar)
            )
        }
    }
}
