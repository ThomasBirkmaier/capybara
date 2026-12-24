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
    /// The place in the exercise's set plan this row was laid out for (`PlannedExercise
    /// .plan(for:)`), stamped when a set before it is deleted and the rows are numbered anew, so
    /// the back-off set keeps the back-off plan (review 17). nil = its `setIndex`, as every row
    /// stored before this field.
    public var planSetIndex: Int?

    public var exercise: PlannedExercise?

    public init() {}

    /// Whether this row holds something the athlete recorded: an explicit check-off, or a weight
    /// or held duration (rows from before `completedAt` existed, seeded data). Pre-created rows
    /// never carry either — the session only pre-fills `reps` — so a plan or session operation
    /// may throw a row away only when this is false (issues #422, #500).
    public var holdsRecordedValue: Bool {
        completedAt != nil || weight > 0 || (durationSeconds ?? 0) > 0
    }

    /// The place in the set plan whose values this row was laid out with.
    public var planIndex: Int { planSetIndex ?? setIndex }

    /// Not performed: the set's measurement value is 0. Which value that is depends on the
    /// effective exercise's `SetLoad`/`SetTarget` (weight when loaded, duration for `.time`, else
    /// reps); defaults to loaded (weight) when the exercise can't be resolved, and once the
    /// exercise was deleted the measure noted then decides (`deletedExerciseMeasure`). A
    /// `.bodyweightPlus` exercise (issue #430) gates on reps: an added weight of 0 ("bodyweight
    /// only") is a valid performed set.
    ///
    /// Review 20: what an exercise is set to measure today must not turn open rows into done ones
    /// or logged sets into skipped ones. Open rows carry the plan's pre-filled reps, so reps count
    /// only on a row the athlete checked off (`completedAt`), or on a finished day where no row
    /// was checked off at all (logged before `completedAt` existed). (A bodyweight exercise later
    /// set to "Weight" still reads its sets as skipped: a loaded set without weight is one.)
    public var isSkipped: Bool {
        let live = exercise?.effectiveExercise.map(DeletedExerciseMeasure.init)
        switch live ?? exercise?.deletedExerciseMeasure ?? .weight {
        case .weight: return weight <= 0
        case .time: return (durationSeconds ?? 0) <= 0
        case .reps: return reps <= 0 || !(completedAt != nil || Self.isLoggedBeforeCheckOffs(exercise?.day))
        }
    }

    /// A finished day none of whose rows carries a check-off time: logged before `completedAt`
    /// existed.
    static func isLoggedBeforeCheckOffs(_ day: TrainingDay?) -> Bool {
        guard let day, day.status == .completed else { return false }
        return !day.exercises.contains { exercise in exercise.loggedSets.contains { $0.completedAt != nil } }
    }
}
