import Foundation
import SwiftData

/// One logged set of a `PlannedExercise` — the per-set "actual" row. Planning stays per-exercise
/// (`plannedSets`/`plannedReps`/`targetRPE`); only logging is per set. The measurement value
/// (weight/reps/duration, depending on the exercise's `SetTarget`/`SetLoad`) being 0 marks a
/// skipped set: it keeps its slot ("Set 3 skipped" stays visible) but contributes nothing to
/// tonnage, the heaviest-set reading or the RPE aggregates.
@Model
public final class LoggedSet {
    public var id: UUID = UUID()
    public var setIndex: Int = 0
    public var reps: Int = 0
    public var weight: Double = 0
    public var rpe: Double?
    /// Held duration in seconds — only meaningful for `.time`-targeted exercises (see
    /// `SetTarget`). nil/0 like the other measurement fields when not performed.
    public var durationSeconds: Double?
    /// When the athlete explicitly checked this set off (swipe-right). Values are written together
    /// with this stamp, so completed ⟺ weight > 0. Cleared when a set is re-activated for editing.
    public var completedAt: Date?

    public var exercise: PlannedExercise?

    public init() {}

    /// Whether this row holds something the athlete recorded: an explicit check-off, or a weight
    /// or held duration (rows from before `completedAt` existed, seeded data). Pre-created rows
    /// never carry either — the session only pre-fills `reps` — so a plan or session operation
    /// may throw a row away only when this is false (issues #422, #500).
    public var holdsRecordedValue: Bool {
        completedAt != nil || weight > 0 || (durationSeconds ?? 0) > 0
    }

    /// Performed ⟺ the set's measurement value > 0. Which value that is depends on the effective
    /// exercise's `SetLoad`/`SetTarget` (weight when loaded, duration for `.time`, else reps);
    /// defaults to loaded (weight) when the exercise can't be resolved. A `.bodyweightPlus`
    /// exercise (issue #430) is not loaded, so it gates on reps like bodyweight work: an added
    /// weight of 0 ("bodyweight only") is a valid performed set.
    public var isSkipped: Bool {
        if exercise?.effectiveExercise?.isLoaded ?? true {
            return weight <= 0
        } else if (exercise?.effectiveExercise?.target ?? .reps) == .time {
            return (durationSeconds ?? 0) <= 0
        } else {
            return reps <= 0
        }
    }
}
