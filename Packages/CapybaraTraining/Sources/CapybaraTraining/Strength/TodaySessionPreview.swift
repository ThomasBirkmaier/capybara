import Foundation

/// The read-only lines the Today tab shows for a planned strength day (issue #512): per exercise
/// its name, the planned sets folded into runs ("4 × 5 @ 8", a top set and back-off sets as two
/// runs) and the weight of the first run, the way the session would suggest it. The view only
/// formats these; nothing is written.
public enum TodaySessionPreview {

    /// The weight shown next to an exercise's sets.
    public enum Weight: Equatable, Sendable {
        /// A working weight in kg: the 1RM-derived suggestion (its middle) or the planned weight.
        case kilograms(Double)
        /// Bodyweight plus this much added weight, in kg.
        case added(Double)
        /// A bodyweight exercise without added weight: shown as "BW" rather than as a missing
        /// weight, so the card tells "no load" apart from "no weight planned".
        case bodyweight
    }

    public struct ExerciseLine: Equatable, Sendable {
        public var id: UUID
        /// nil for a slot without an exercise yet.
        public var name: String?
        public var target: SetTarget
        public var groups: [InterchangePlanSummary.SetGroup]
        public var weight: Weight?

        public init(
            id: UUID, name: String?, target: SetTarget, groups: [InterchangePlanSummary.SetGroup], weight: Weight?
        ) {
            self.id = id
            self.name = name
            self.target = target
            self.groups = groups
            self.weight = weight
        }
    }

    /// One line per planned exercise of `day`, in the day's order. Exercises skipped for the
    /// session are left out. `increment` is the working-weight step the suggestion snaps to;
    /// `curves` the athlete's `LoadCurves` (issue #734).
    public static func lines(
        for day: TrainingDay, allMetrics: [Exercise], snapshots: [StrengthSnapshot], increment: Double,
        curves: LoadCurves = .standard
    ) -> [ExerciseLine] {
        let snapshot = PhysiologyResolver.snapshot(for: day.date, in: snapshots)
        let block = day.cycle?.block
        return day.sortedExercises
            .filter { $0.status != .skipped }
            .map { exercise in
                let plans = exercise.resolvedSetPlans
                let groups = InterchangePlanSummary.grouped(plans)
                let weight = groups.first.flatMap { group in
                    self.weight(
                        for: exercise, plan: group.set, allMetrics: allMetrics, snapshot: snapshot,
                        block: block, increment: increment, curves: curves
                    )
                }
                return ExerciseLine(
                    id: exercise.id, name: exercise.displayName,
                    target: exercise.effectiveExercise?.target ?? .reps, groups: groups, weight: weight
                )
            }
    }

    /// Review L31: whether the Today card asks for a 1-rep max. It does while neither the athlete
    /// nor the block has one at all and the strength day has a loaded exercise without a weight
    /// to show, as then no weight can be suggested; one entered 1-rep max ends it.
    public static func asksForOneRepMax(
        day: TrainingDay, lines: [ExerciseLine], snapshots: [StrengthSnapshot]
    ) -> Bool {
        guard !day.isCycling else { return false }
        let snapshot = PhysiologyResolver.snapshot(for: day.date, in: snapshots)
        let known = (snapshot?.oneRepMaxes.values.map { $0 } ?? [])
            + (day.cycle?.block?.plannedOneRepMaxes.values.map { $0 } ?? [])
        guard !known.contains(where: { $0 > 0 }) else { return false }
        return lines.contains { $0.name != nil && $0.target == .reps && $0.weight == nil }
    }

    // swiftlint:disable:next function_parameter_count
    static func weight(
        for exercise: PlannedExercise, plan: SetPlan, allMetrics: [Exercise], snapshot: StrengthSnapshot?,
        block: TrainingBlock?, increment: Double, curves: LoadCurves = .standard
    ) -> Weight? {
        let load = exercise.effectiveExercise?.load ?? .loaded
        if load == .bodyweight { return .bodyweight }
        if let range = SessionSuggestions.range(
            for: exercise, plan: plan, allMetrics: allMetrics, snapshot: snapshot, block: block,
            increment: increment, curves: curves
        ), range.mid > 0 {
            return .kilograms(range.mid)
        }
        // A planned weight only describes the exercise it was planned for (issue #430).
        let planned = exercise.planWeightsApply ? (plan.weight ?? 0) : 0
        switch load {
        case .loaded: return planned > 0 ? .kilograms(planned) : nil
        case .bodyweightPlus: return planned > 0 ? .added(planned) : .bodyweight
        case .bodyweight: return .bodyweight
        }
    }
}
