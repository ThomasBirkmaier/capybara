import Foundation

/// One set row's planned targets. The exercise-level plan fields
/// (`plannedReps`/`targetRPE`/`plannedWeightManual`/`plannedDurationManual`) stay the uniform
/// base; per-set overrides (stored as JSON on `PlannedExercise.setPlansData`) let each set stand
/// on its own — top-set/backoff schemes, ramped accessories. `weight` is the manual target of
/// accessory lifts; main lifts and variations derive their range from reps/RPE via the 1RM
/// instead. `durationSeconds` is the manual hold-time target for `.time`-targeted exercises
/// (see `SetTarget`); unrelated to `weight`/`reps` — a stretch plans a duration, not reps.
///
/// `isAMRAP` (issue #408) marks a `.reps`-target row as "as many reps as possible": `reps` stays
/// the base — the minimum and the basis the weight suggestion is derived from — while the row
/// reads "AMRAP" instead of a fixed count. Meaningless for `.time` targets (see
/// `isAMRAP(for:)`). Legacy JSON without the key decodes as `false`.
nonisolated public struct SetPlan: Codable, Equatable, Sendable {
    public var reps: Int
    public var rpe: Double
    public var weight: Double?
    public var durationSeconds: Double?
    public var isAMRAP: Bool

    public init(
        reps: Int, rpe: Double, weight: Double? = nil, durationSeconds: Double? = nil, isAMRAP: Bool = false
    ) {
        self.reps = reps
        self.rpe = rpe
        self.weight = weight
        self.durationSeconds = durationSeconds
        self.isAMRAP = isAMRAP
    }

    private enum CodingKeys: String, CodingKey {
        case reps, rpe, weight, durationSeconds, isAMRAP
    }

    /// Hand-written so rows persisted before `isAMRAP` existed (no such key) still decode —
    /// a throwing decode would make `PlannedExercise.setPlanOverrides` drop every override.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reps = try container.decode(Int.self, forKey: .reps)
        rpe = try container.decode(Double.self, forKey: .rpe)
        weight = try container.decodeIfPresent(Double.self, forKey: .weight)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        isAMRAP = try container.decodeIfPresent(Bool.self, forKey: .isAMRAP) ?? false
    }

    /// Whether the row is AMRAP for an exercise measured by `target` — only `.reps` targets can
    /// be AMRAP; a stale flag on a `.time` exercise is ignored.
    public func isAMRAP(for target: SetTarget) -> Bool { isAMRAP && target == .reps }

    /// "5+" detail line for an AMRAP row's base reps; nil when no base is set.
    public var amrapBaseLabel: String? { reps > 0 ? "\(reps)+" : nil }
}
