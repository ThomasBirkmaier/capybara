import Foundation
import SwiftData

/// One exercise slot within a training day. Holds the **plan** (target: sets/reps/RPE, optional
/// manual weight — always per exercise) and the **log** (actual: per-set `loggedSets`).
///
/// `exercise` is the planned library exercise. If the user spontaneously swaps it at log time
/// (equipment unavailable), `loggedExercise` records the substitute; the effective exercise is
/// `loggedExercise ?? exercise`, or none once the exercise its sets were logged for was deleted.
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

    /// Issue #1114: set when the exercise this slot's sets were logged for was deleted from the
    /// library: which value measured them (`DeletedExerciseMeasure`). `exercise` still holds the
    /// plan when a substitute was deleted, but the sets are not its. Optional, so every
    /// pre-existing row reads "not deleted" with no migration.
    var deletedExerciseMeasureRaw: String?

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

    /// Typed view of `deletedExerciseMeasureRaw`; nil while the exercise of the sets is live.
    public var deletedExerciseMeasure: DeletedExerciseMeasure? {
        get { deletedExerciseMeasureRaw.flatMap(DeletedExerciseMeasure.init(rawValue:)) }
        set { deletedExerciseMeasureRaw = newValue?.rawValue }
    }

    /// The exercise actually performed (substitute if set, else the planned one); nil once the
    /// one the sets were logged for was deleted, so they never count for the planned one.
    public var effectiveExercise: Exercise? {
        loggedExercise ?? (deletedExerciseMeasureRaw == nil ? exercise : nil)
    }

    /// Name for display: the live effective exercise, or the snapshot captured when its library
    /// exercise was deleted. nil only for a genuinely-empty slot (never assigned), which the UI
    /// renders as "Choose exercise".
    public var displayName: String? {
        if let name = effectiveExercise?.name { return name }
        return exerciseNameSnapshot.isEmpty ? nil : exerciseNameSnapshot
    }

    /// Which of its day's slots of the same planned exercise this one is (0 = the first), as
    /// "Also apply to the coming weeks" finds it again there (review 16).
    public var occurrence: Int {
        guard let day, let id = exercise?.id else { return 0 }
        let slots = day.sortedExercises.filter { $0.exercise?.id == id }
        return slots.firstIndex { $0.id == self.id } ?? 0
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

    /// Plan for one logged row: of its place in the plan (`LoggedSet.planIndex`), which a set
    /// deleted before it doesn't shift (review 17).
    public func plan(for set: LoggedSet) -> SetPlan {
        plan(forSet: set.planIndex)
    }

    /// `plan` as the athlete is shown it under the exercise done: without its weight where the
    /// plan's weights describe another kind of load (`planWeightsApply`), so a Pull-Up done in
    /// place of a 60 kg Lat Pulldown never reads "Plan +60 kg" (review 26).
    public func shownPlan(_ plan: SetPlan) -> SetPlan {
        guard !planWeightsApply else { return plan }
        var shown = plan
        shown.weight = nil
        return shown
    }

    /// The plan a logged row is compared with on screen: nil for a set added beyond the plan, which
    /// has none of its own (review 28), else `shownPlan` of its place.
    public func displayedPlan(for set: LoggedSet) -> SetPlan? {
        guard plannedSets > 0, set.planIndex < plannedSets else { return nil }
        return shownPlan(plan(for: set))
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
