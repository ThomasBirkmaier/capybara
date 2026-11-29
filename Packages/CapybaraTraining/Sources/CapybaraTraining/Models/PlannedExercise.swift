import Foundation
import SwiftData

/// One exercise slot within a training day. Holds the **plan** (target: sets/reps/RPE, optional
/// manual weight — always per exercise) and the **log** (actual: per-set `loggedSets`).
///
/// `exercise` is the planned library exercise. If the user spontaneously swaps it at log time
/// (equipment unavailable), `loggedExercise` records the substitute; the effective exercise is
/// `loggedExercise ?? exercise`.
@Model
public final class PlannedExercise {
    public var id: UUID = UUID()
    public var sortOrder: Int = 0

    /// Planned library exercise.
    public var exercise: Exercise?
    /// Substitute chosen at log time; nil = no substitution.
    public var loggedExercise: Exercise?

    /// Denormalized display name, stamped when the referenced library exercise is deleted (the
    /// `Exercise.plannedSlots`/`substitutedSlots` inverses nullify `exercise`/`loggedExercise` on
    /// delete). Empty while the live exercise still resolves — `displayName` prefers the live
    /// name, so the snapshot is a pure fallback that keeps past blocks readable.
    public var exerciseNameSnapshot: String = ""

    // Plan (target)
    public var plannedSets: Int = 0
    public var plannedReps: Int = 0
    public var targetRPE: Double = 0
    /// Manual planned weight for accessory (non-main) lifts; main lifts derive their range from 1RM.
    public var plannedWeightManual: Double?
    /// Manual planned hold-time target (seconds) for `.time`-targeted exercises (see
    /// `SetTarget`) — mirrors `plannedWeightManual`.
    public var plannedDurationManual: Double?
    /// Per-set plan overrides as JSON (`[SetPlan]`). nil/empty ⇒ the exercise-level base applies
    /// uniformly to all `plannedSets` rows.
    var setPlansData: Data?

    public var note: String = ""

    /// Issue #415: whether this exercise was skipped for the session. Persisted, defaulted so
    /// every pre-existing row stays `.planned` with no migration.
    var statusRawValue: String = "planned"

    /// Issue #543: the athlete's answer to this exercise's day-form suggestion (issue #511).
    /// Optional, so every pre-existing row reads "not answered yet" with no migration.
    var dailyFormDecisionRawValue: String?

    public var day: TrainingDay?

    /// Per-set log rows.
    @Relationship(deleteRule: .cascade, inverse: \LoggedSet.exercise)
    var loggedSets: [LoggedSet] = []

    /// Memoization for `setPlanOverrides`, keyed on `setPlansData` — see `DecodeCache`. Internal
    /// (not `private`) so the issue #320 regression tests can assert on `decodeCount` via
    /// `@testable import`.
    @Transient var setPlanOverridesCache = DecodeCache<[SetPlan]>()

    public init() {}

    /// Typed view of `statusRawValue`. Falls back to `.planned`.
    public var status: PlannedExerciseStatus {
        get { PlannedExerciseStatus(rawValue: statusRawValue) ?? .planned }
        set { statusRawValue = newValue.rawValue }
    }

    /// Typed view of `dailyFormDecisionRawValue`; nil while the suggestion is unanswered.
    public var dailyFormDecision: DailyFormDecision? {
        get { dailyFormDecisionRawValue.flatMap(DailyFormDecision.init(rawValue:)) }
        set { dailyFormDecisionRawValue = newValue?.rawValue }
    }

    /// The exercise actually performed (substitute if set, else the planned one).
    public var effectiveExercise: Exercise? { loggedExercise ?? exercise }

    /// Name for display: the live effective exercise, or the snapshot captured when its library
    /// exercise was deleted. nil only for a genuinely-empty slot (never assigned), which the UI
    /// renders as "Choose exercise".
    public var displayName: String? {
        if let name = effectiveExercise?.name { return name }
        return exerciseNameSnapshot.isEmpty ? nil : exerciseNameSnapshot
    }

    /// Whether this slot's planned weights describe its effective exercise: false when a live
    /// substitution swapped in an exercise with a different `SetLoad` (e.g. a 60 kg Lat Pulldown
    /// plan swapped for a bodyweight + weight Pull-Up), whose plan weights would otherwise seed a
    /// meaningless "+60 kg" (issue #430).
    public var planWeightsApply: Bool {
        guard let planned = exercise, let effective = effectiveExercise else { return true }
        return planned.load == effective.load
    }

    /// Clears every planned weight — the exercise-level `plannedWeightManual` and each per-set
    /// override's `weight` — leaving reps/RPE/duration untouched. Used when the slot's exercise
    /// changes to a different `SetLoad`, so a weight planned for one mode never carries over.
    public func clearPlannedWeights() {
        plannedWeightManual = nil
        let overrides = setPlanOverrides
        guard overrides.contains(where: { $0.weight != nil }) else { return }
        setPlanOverrides = overrides.map { plan in
            var cleared = plan
            cleared.weight = nil
            return cleared
        }
    }

    // MARK: - Per-set plan

    /// The exercise-level plan as a `SetPlan` — the template for rows without an override.
    public var baseSetPlan: SetPlan {
        SetPlan(
            reps: plannedReps, rpe: targetRPE, weight: plannedWeightManual,
            durationSeconds: plannedDurationManual
        )
    }

    /// Decoded per-set overrides; empty when the plan is uniform (exercise-wise). Decodes once
    /// per distinct backing blob (see `DecodeCache`) rather than on every read.
    public var setPlanOverrides: [SetPlan] {
        get {
            setPlanOverridesCache.resolve(setPlansData, fallback: []) {
                try? JSONDecoder().decode([SetPlan].self, from: $0)
            }
        }
        set {
            setPlansData = newValue.isEmpty ? nil : StoredJSON.encode(newValue, keeping: setPlansData)
        }
    }

    /// The resolved plan of every set row — always `plannedSets` entries: the override where one
    /// exists, the exercise-level base for the rest.
    public var resolvedSetPlans: [SetPlan] {
        let overrides = setPlanOverrides
        let base = baseSetPlan
        return (0..<max(plannedSets, 0)).map { $0 < overrides.count ? overrides[$0] : base }
    }

    /// Plan for one set row; rows beyond the stored overrides (and gym-added sets) get the base.
    public func plan(forSet index: Int) -> SetPlan {
        let overrides = setPlanOverrides
        guard index >= 0, index < overrides.count else { return baseSetPlan }
        return overrides[index]
    }

    /// Replaces the whole per-set plan: `plannedSets` becomes the count. A uniform list collapses
    /// back into the exercise-level base (no overrides stored), so untouched plans keep the compact
    /// exercise-wise shape and progression math stays meaningful. A uniform all-AMRAP list is NOT
    /// collapsed (issue #408): the base can never be AMRAP, so it is stored as overrides.
    public func updateSetPlans(_ plans: [SetPlan]) {
        plannedSets = plans.count
        if let first = plans.first, !first.isAMRAP, plans.allSatisfy({ $0 == first }) {
            plannedReps = first.reps
            targetRPE = first.rpe
            plannedWeightManual = first.weight
            plannedDurationManual = first.durationSeconds
            setPlanOverrides = []
        } else {
            setPlanOverrides = plans
        }
    }

    // MARK: - Log (per-set only)

    /// Set rows ordered by their slot index.
    public var sortedLoggedSets: [LoggedSet] { loggedSets.sorted { $0.setIndex < $1.setIndex } }

    /// Sets actually performed (measurement value > 0 — see `LoggedSet.isSkipped`).
    public var performedSets: [LoggedSet] { sortedLoggedSets.filter { !$0.isSkipped } }

    /// True once any set has been performed.
    public var isLogged: Bool { !performedSets.isEmpty }

    /// Heaviest performed weight, or nil if nothing was logged or the exercise isn't
    /// loaded (see `SetLoad`).
    public var heaviestWeight: Double? {
        guard effectiveExercise?.isLoaded ?? true else { return nil }
        return performedSets.map(\.weight).max()
    }

    /// Tonnage contribution: Σ reps·weight over performed sets. 0 until anything is logged, or
    /// always 0 for a non-loaded exercise (see `SetLoad`) — bodyweight reps/time exercises are
    /// excluded from tonnage entirely.
    public var tonnage: Double {
        guard effectiveExercise?.isLoaded ?? true else { return 0 }
        return performedSets.reduce(0) { $0 + Double($1.reps) * $1.weight }
    }
}
