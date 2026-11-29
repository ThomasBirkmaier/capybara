import Foundation

/// Issue #516: how a deload week is lighter than the week it replaces. Applied by "Create weeks"
/// to every exercise of a deload week, on top of the progression reached so far.
///
/// - `setsPercent`: fewer sets, in percent (40 ⇒ 5 sets become 3). At least one set stays.
/// - `weightPercent`: lighter planned weights, in percent. Only exercises with a planned weight
///   are affected; main lifts get lighter through the lower RPE, since their load comes from the
///   1RM and the target RPE.
/// - `rpeDrop`: lower target RPE, in RPE points.
nonisolated public struct DeloadRule: Codable, Equatable, Sendable {
    public var setsPercent: Int
    public var weightPercent: Int
    public var rpeDrop: Double

    /// The form's default: 40 % fewer sets, 2 RPE lower.
    public static let standard = DeloadRule(setsPercent: 40, weightPercent: 0, rpeDrop: 2)

    public static let setsPercentRange = 0...80
    public static let weightPercentRange = 0...50
    public static let rpeDropRange = 0.0...4.0

    public init(setsPercent: Int, weightPercent: Int, rpeDrop: Double) {
        self.setsPercent = setsPercent
        self.weightPercent = weightPercent
        self.rpeDrop = rpeDrop
    }

    private enum CodingKeys: String, CodingKey {
        case setsPercent, weightPercent, rpeDrop
    }

    /// Missing keys fall back to the standard rule, so a later field never breaks a stored plan.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        setsPercent = try container.decodeIfPresent(Int.self, forKey: .setsPercent) ?? Self.standard.setsPercent
        weightPercent = try container.decodeIfPresent(Int.self, forKey: .weightPercent)
            ?? Self.standard.weightPercent
        rpeDrop = try container.decodeIfPresent(Double.self, forKey: .rpeDrop) ?? Self.standard.rpeDrop
    }

    /// The set count after the deload: `sets` reduced by `setsPercent`, rounded, at least 1
    /// (0 stays 0).
    public func sets(from sets: Int) -> Int {
        guard sets > 0 else { return 0 }
        let factor = 1 - Double(clampedSetsPercent) / 100
        return max(1, Int((Double(sets) * factor).rounded()))
    }

    /// A planned weight after the deload, on a 0.5 kg grid. 0 (bodyweight) stays 0.
    public func weight(from weight: Double) -> Double {
        guard weight > 0, clampedWeightPercent > 0 else { return weight }
        let lighter = weight * (1 - Double(clampedWeightPercent) / 100)
        return (lighter * 2).rounded() / 2
    }

    /// A target RPE after the deload. 0 (unset) stays 0.
    public func rpe(from rpe: Double) -> Double {
        guard rpe > 0 else { return rpe }
        let drop = min(max(rpeDrop, Self.rpeDropRange.lowerBound), Self.rpeDropRange.upperBound)
        return min(max(rpe - drop, RPETable.minRPE), RPETable.maxRPE)
    }

    private var clampedSetsPercent: Int {
        min(max(setsPercent, Self.setsPercentRange.lowerBound), Self.setsPercentRange.upperBound)
    }

    private var clampedWeightPercent: Int {
        min(max(weightPercent, Self.weightPercentRange.lowerBound), Self.weightPercentRange.upperBound)
    }
}

/// Issue #516: the block form's deload choice — which weeks (1-based, week 1 never) and how
/// light. Stored on the block's root cycle (`TrainingCycle.deloadPlan`).
nonisolated public struct DeloadPlan: Codable, Equatable, Sendable {
    /// 1-based week numbers, sorted, each ≥ 2.
    public var weeks: [Int]
    public var rule: DeloadRule

    public init(weeks: [Int], rule: DeloadRule = .standard) {
        self.weeks = Array(Set(weeks.filter { $0 >= 2 })).sorted()
        self.rule = rule
    }

    public func isDeload(week: Int) -> Bool {
        weeks.contains(week)
    }
}

/// Issue #516: the progression of a block's weeks in plain numbers, for the form and for
/// "Create weeks". Week 1 is the planned week; every later ordinary week advances the progression
/// by one step; a deload week doesn't advance it (it is the previous step, lightened), so the
/// week after a deload carries on where the block left off.
nonisolated public enum BlockWeeks {
    /// The block form's week range.
    public static let weeksRange = 1...16

    /// How many progression steps week `iteration` (0-based; 0 = week 1) has: the ordinary
    /// weeks among weeks 2...iteration+1. A deload week counts the steps before it.
    public static func progressionSteps(iteration: Int, deload: DeloadPlan?) -> Int {
        guard iteration > 0 else { return 0 }
        return (1...iteration).filter { !(deload?.isDeload(week: $0 + 1) ?? false) }.count
    }
}

extension ProgressionGenerator {
    /// Lightens one exercise's (already progressed) plan by the deload rule: fewer sets (per-set
    /// rows trimmed from the end), lighter planned weights, lower RPE.
    static func deloaded(_ base: ExercisePlan, rule: DeloadRule) -> ExercisePlan {
        var result = base
        result.plannedSets = rule.sets(from: base.plannedSets)
        result.targetRPE = rule.rpe(from: base.targetRPE)
        result.plannedWeightManual = base.plannedWeightManual.map(rule.weight(from:))
        result.setPlans = base.setPlans.prefix(result.plannedSets).map { plan in
            var lighter = plan
            lighter.rpe = rule.rpe(from: plan.rpe)
            lighter.weight = plan.weight.map(rule.weight(from:))
            return lighter
        }
        return result
    }
}
