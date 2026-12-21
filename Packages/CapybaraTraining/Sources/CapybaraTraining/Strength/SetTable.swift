import Foundation

/// The one exercise card of a planned and a trained strength session (issue #1030): which
/// columns an exercise's set rows have, whether a done set shows its plan under it, and the short
/// form of the sets in the card's heading. The app draws the card (`SetTableCard`); the rules
/// live here so they are tested.
public enum SetTable {

    /// A value column of a set row, in the order the card shows them.
    nonisolated public enum Column: Equatable, Sendable {
        case weight, reps, time, rpe
    }

    /// Weight, reps and RPE for loaded and bodyweight + weight exercises; reps and RPE for plain
    /// bodyweight work; the hold time and RPE for anything held for time.
    public static func columns(load: SetLoad, target: SetTarget) -> [Column] {
        if target == .time { return [.time, .rpe] }
        if load.recordsWeight { return [.weight, .reps, .rpe] }
        return [.reps, .rpe]
    }

    // MARK: - A done set against its plan

    /// What a set was done with, apart from the `@Model`, so the rule stays pure.
    nonisolated public struct Done: Equatable, Sendable {
        public var weight: Double
        public var reps: Int
        public var rpe: Double?
        public var durationSeconds: Double?

        public init(weight: Double, reps: Int, rpe: Double?, durationSeconds: Double? = nil) {
            self.weight = weight
            self.reps = reps
            self.rpe = rpe
            self.durationSeconds = durationSeconds
        }
    }

    /// Tolerances: a weight counts as different from 10 g on, a hold from one second, and an RPE
    /// from a quarter point, the threshold the set rows always used to show "8.5/8" (#404).
    static let weightTolerance = 0.01
    static let durationTolerance = 1.0
    static let rpeTolerance = 0.25

    /// Whether a set's plan stands under it: only for a done set (`done` non-nil) with a plan
    /// (`plan` nil for an exercise added at the gym) that it departed from in weight (outside
    /// `range` when the plan suggests one, else apart from the planned weight), reps (for AMRAP
    /// only below the base), hold time or RPE.
    public static func showsPlan(
        done: Done?, plan: SetPlan?, range: WeightSuggestion.Range?, load: SetLoad, target: SetTarget
    ) -> Bool {
        guard let done, let plan else { return false }
        return weightDeparts(done, plan, range: range, load: load, target: target)
            || repsDepart(done, plan, target: target)
            || durationDeparts(done, plan, target: target)
            || rpeDeparts(done, plan)
    }

    private static func weightDeparts(
        _ done: Done, _ plan: SetPlan, range: WeightSuggestion.Range?, load: SetLoad, target: SetTarget
    ) -> Bool {
        guard load.recordsWeight, target != .time else { return false }
        if load.isAddedWeight {
            // Bodyweight + weight plans the added weight; none planned means bodyweight only.
            return abs(done.weight - (plan.weight ?? 0)) > weightTolerance
        }
        if let range {
            return done.weight < range.min - weightTolerance || done.weight > range.max + weightTolerance
        }
        guard let planned = plan.weight, planned > 0 else { return false }
        return abs(done.weight - planned) > weightTolerance
    }

    private static func repsDepart(_ done: Done, _ plan: SetPlan, target: SetTarget) -> Bool {
        guard target == .reps, plan.reps > 0 else { return false }
        if plan.isAMRAP(for: target) { return done.reps < plan.reps }
        return done.reps != plan.reps
    }

    private static func durationDeparts(_ done: Done, _ plan: SetPlan, target: SetTarget) -> Bool {
        guard target == .time, let planned = plan.durationSeconds, planned > 0 else { return false }
        return abs((done.durationSeconds ?? 0) - planned) >= durationTolerance
    }

    private static func rpeDeparts(_ done: Done, _ plan: SetPlan) -> Bool {
        guard plan.rpe > 0, let actual = done.rpe else { return false }
        return abs(actual - plan.rpe) >= rpeTolerance
    }

    // MARK: - Short form in the heading

    /// The sets in a few characters, right in the card's heading.
    nonisolated public enum ShortForm: Equatable, Sendable {
        /// "4 × 6 @ 72.5 kg": a done loaded exercise's top set and how many sets reached it.
        case topSet(sets: Int, reps: Int, weight: Double)
        /// "3 × 5": planned sets sharing their reps.
        case setsReps(sets: Int, reps: Int)
        /// "3 × 0:45": planned sets sharing their hold time.
        case setsTime(sets: Int, seconds: Double)
        /// "3 sets": anything else.
        case sets(Int)
    }

    /// The planned sets' short form; nil without a planned set.
    public static func plannedShortForm(_ plans: [SetPlan], target: SetTarget) -> ShortForm? {
        guard let first = plans.first else { return nil }
        if target == .time {
            if let seconds = first.durationSeconds, seconds > 0,
               plans.allSatisfy({ $0.durationSeconds == seconds }) {
                return .setsTime(sets: plans.count, seconds: seconds)
            }
            return .sets(plans.count)
        }
        let isAMRAP = plans.contains { $0.isAMRAP(for: target) }
        if !isAMRAP, first.reps > 0, plans.allSatisfy({ $0.reps == first.reps }) {
            return .setsReps(sets: plans.count, reps: first.reps)
        }
        return .sets(plans.count)
    }

    /// A trained exercise's short form: its top set when it is loaded (the summary's rule, see
    /// `StrengthSessionSummary.topSet`), else the number of done sets; nil when none was done.
    public static func doneShortForm(of slot: PlannedExercise) -> ShortForm? {
        let performed = slot.performedSets
        guard !performed.isEmpty else { return nil }
        if let exercise = slot.effectiveExercise,
           let top = StrengthSessionSummary.topSet(
            of: performed, exercise: exercise,
            axis: LiftProgression.LiftAxis(load: exercise.load, target: exercise.target)
           ) {
            return .topSet(sets: top.sets, reps: top.reps, weight: top.weight)
        }
        return .sets(performed.count)
    }
}

extension SetTable.Done {
    /// A logged set's values.
    public init(_ set: LoggedSet) {
        self.init(weight: set.weight, reps: set.reps, rpe: set.rpe, durationSeconds: set.durationSeconds)
    }
}
