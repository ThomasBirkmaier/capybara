import Foundation

/// Central-nervous-system strain of planned work — how hard a set taxes the athlete
/// *systemically*, as opposed to the muscle-local volume `TonnageDistribution` measures.
///
/// Two orthogonal parts (issue #216):
///
/// - a per-exercise **strain factor** ∈ (0…1], since issue #862 the exercise's systemic load
///   per hard set from the catalog rubric (moved muscle mass, absolute load, axial loading,
///   stabilisation: squat 1.0 … machine isolation 0.05), kept in `Exercise.strainFactor`;
/// - a per-set **intensity curve** over the relative intensity `p = RPETable.fraction(reps:rpe:)`
///   — derived from reps + RPE alone, so no 1RM is needed and accessories work too:
///
///       setStrain = strainFactor × reps × exp(k × (p − 1)),  k = 10.4
///
/// Calibration: 1 rep @ 100 % costs ≈ 2.5× a full 6-rep set @ RPE 6 (≈ 74 %) — strain per rep
/// doubles every ln 2 ÷ k ≈ 6.7 % closer to the 1RM. That covers the motivating example:
/// 1×300 kg @ RPE 10 strains far more than 6×200 kg @ RPE 6.
///
/// Only lifting kinds (`.mainLift`/`.variation`/`.accessory`) bear strain; the movement kinds
/// (warm-up/mobility/stretch/rehab) carry no factor and produce none. `.time`-target sets
/// produce no strain either (no reps/RPE intensity to derive it from); bodyweight reps do.
/// Unit: dimensionless strain points.
///
/// `nonisolated` like `OneRepMax` — reads `@Model` objects through nonisolated accessors,
/// the maths itself is pure.
nonisolated public enum Strain {

    /// Steepness `k` of the intensity curve: strain per rep doubles every ln 2 ÷ k ≈ 6.7 %
    /// closer to the 1RM.
    public static let steepness = 10.4

    // MARK: - Factor resolution

    /// True when `kind` bears strain at all — the three lifting kinds. Movement work
    /// (warm-up/mobility/stretch/rehab) has no factor and produces no strain.
    public static func bearsStrain(_ kind: ExerciseKind) -> Bool {
        switch kind {
        case .mainLift, .variation, .accessory: true
        case .warmUp, .mobility, .stretch, .rehab: false
        }
    }

    /// Fallback factor when neither the exercise nor (for a variation) its base carries an own
    /// value. Main lifts are heavy systemic barbell work (0.9, squat/deadlift territory),
    /// variations sit just below the lift they derive from (0.85), and the accessory default is
    /// deliberately low (0.2, issue #862) because the bucket's median is isolation work the
    /// rubric scores 0.05–0.3; the heavy compound accessories carry their own values in
    /// `ExerciseCatalog`. Non-lifting kinds return nil (no strain).
    public static func defaultFactor(for kind: ExerciseKind) -> Double? {
        switch kind {
        case .mainLift: 0.9
        case .variation: 0.85
        case .accessory: 0.2
        case .warmUp, .mobility, .stretch, .rehab: nil
        }
    }

    /// The factor governing `metric`'s sets: its own `strainFactor`, else — for a variation —
    /// the base exercise's own factor (single level via `oneRMBaseExerciseId`, mirroring
    /// `OneRepMax.effective`: chains are not walked), else the kind default. nil for
    /// non-lifting kinds — they produce no strain. Non-positive stored values fall through to
    /// the next fallback (like `OneRepMax` ignores a non-positive `oneRMFactor`), so the
    /// documented (0…1] reading holds for every resolved factor.
    public static func effectiveFactor(for metric: Exercise, allMetrics: [Exercise]) -> Double? {
        guard bearsStrain(metric.kind) else { return nil }
        if let own = metric.strainFactor, own > 0 { return own }
        if metric.kind == .variation,
           let baseId = metric.oneRMBaseExerciseId,
           let base = allMetrics.first(where: { $0.id == baseId }),
           let baseFactor = base.strainFactor, baseFactor > 0 {
            return baseFactor
        }
        return defaultFactor(for: metric.kind)
    }

    // MARK: - Per-set strain

    /// Strain of one set: `factor × reps × exp(k × (p − 1))` with `p` the set's relative
    /// intensity from `RPETable.fraction(reps:rpe:)`. Non-positive reps produce 0.
    public static func setStrain(factor: Double, reps: Int, rpe: Double) -> Double {
        guard reps > 0 else { return 0 }
        let intensity = RPETable.fraction(reps: reps, rpe: rpe)
        return factor * Double(reps) * exp(steepness * (intensity - 1))
    }

    // MARK: - Exercise-level aggregation

    /// The slot's total planned strain: Σ `setStrain` over the resolved set plans (planned reps
    /// × target RPE — the same planned basis as `TonnageDistribution.plannedTonnage`, see #217).
    /// 0 when the effective exercise is missing, bears no strain (non-lifting kinds) or targets
    /// `.time`; log-only extras (`plannedSets == 0`) contribute nothing.
    public static func plannedStrain(_ exercise: PlannedExercise, allMetrics: [Exercise]) -> Double {
        guard let metric = exercise.effectiveExercise,
              metric.target == .reps,
              let factor = effectiveFactor(for: metric, allMetrics: allMetrics)
        else { return 0 }
        return exercise.resolvedSetPlans.reduce(0) { sum, plan in
            sum + setStrain(factor: factor, reps: plan.reps, rpe: plan.rpe)
        }
    }
}
