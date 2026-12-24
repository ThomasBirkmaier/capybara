import Foundation

/// Planned-volume analysis over a set of training days: total tonnage split across muscle
/// groups (weighted per exercise via `Exercise.muscleShares`) plus the per-exercise
/// breakdown and the group→exercise `links` that `MuscleGroupBreakdown` reads for its
/// per-muscle drill-down — and, folded into the same pass (issue #217), each exercise's planned
/// CNS **strain** (`Strain.plannedStrain`), aggregated into `Result.strainTotal`. The strain
/// aggregation currently has no UI consumer — its only one, the block-level sankey, was deleted
/// in issue #378 — and is deliberately retained for a planned strain overview.
///
/// "Planned" means the resolved set plans (`PlannedExercise.resolvedSetPlans`): reps × the
/// 1RM-derived range midpoint for main lifts/variations, the manual set weight otherwise —
/// exactly the day planner's tonnage KPI, so both surfaces always agree. Log-only extras
/// (plannedSets == 0) carry no plan and contribute nothing.
///
/// Tonnage and strain are orthogonal (see `Strain`): a loaded lift bears both, a bodyweight
/// accessory bears strain but **no** tonnage, and a loaded warm-up bears tonnage but no strain.
/// The exercise set is therefore the **union** — an exercise appears whenever it has planned
/// tonnage *or* planned strain, so a strain-only exercise (no tonnage) and a tonnage-only one
/// (no strain) both surface correctly. Muscle groups stay tonnage-only (strain has no
/// muscle-group split).
///
/// Issue #506: the Statistics screen's muscle distribution now counts **hard sets per muscle and
/// week** (`Measure.hardSets`) instead of tonnage — tonnage favored heavy leg work over arms and
/// let pull-ups and dips count for nothing, while the question is "does every muscle get enough
/// work?". Every load type counts (bodyweight, added weight, holds). The same `Result` carries
/// either measure: under `.hardSets` every `tonnage` field below holds hard sets per week, the
/// strain fields stay 0, and the per-exercise split works exactly the same. Tonnage (`.tonnage`,
/// the default) stays for the day planner's KPI and the distribution's "Load" figure.
///
/// Issue #862: under `.hardSets` a muscle counts a set the way Claude counts it (`MuscleSetCredit`):
/// 1 for each of the exercise's direct muscles, 0.5 for every other muscle with a share of at
/// least 15 %, instead of the set split by the shares. A squat set is a full set for quads and
/// glutes, half a set for the lower back, so the groups add up to more than the exercises' hard
/// sets, and a group's `share` is its part of the groups' sum.
///
/// MainActor-isolated by the project default since it reads `@Model` objects
/// (mirrors `BlockPlanner`); the maths itself is pure.
public enum TonnageDistribution {

    /// What the distribution adds up (issue #506): `tonnage` (kg × reps; strain folded in, see the
    /// type doc) or `hardSets` (hard sets per week — see `isHardSet`/`weekCount`; no strain).
    public enum Measure: Sendable, Hashable {
        case tonnage
        case hardSets
    }

    /// The lowest RPE that makes a set a hard set (issue #506). A performed set counts by its
    /// logged RPE, or — when none was logged — by its planned RPE; a planned set by its target RPE.
    public static let hardSetMinimumRPE = 7.0

    /// Which values the distribution is computed from (issue #256): `planned` reads the resolved
    /// set plans (see `plannedTonnage`), `actual` reads what was actually logged
    /// (`PlannedExercise.tonnage` over `performedSets`). Actual mode carries no strain — there is
    /// no "actual strain" computation, so `Result.strainTotal` is always 0.
    public enum Values: Sendable, Hashable {
        case planned
        case actual
    }

    /// One muscle group's slice, sorted heaviest-first. `group == nil` collects the tonnage of
    /// exercises without any share assignment ("no group") and always sorts last.
    public struct GroupSlice: Equatable {
        public var group: MuscleGroup?
        public var tonnage: Double
        /// Fraction of the total (0…1).
        public var share: Double
    }

    /// One exercise's total planned tonnage and planned CNS strain. `groupIndex` is the
    /// exercise's *dominant* group (largest share) as an index into `Result.groups`. `strain`
    /// (issue #217) has no UI consumer today (see the type doc); a strain-only exercise
    /// (bodyweight accessory) has `tonnage == 0` and `strain > 0`, a loaded warm-up the reverse.
    public struct ExerciseSlice: Equatable {
        public var exerciseId: UUID
        public var name: String
        public var tonnage: Double
        public var strain: Double
        public var groupIndex: Int
    }

    /// One ribbon: `tonnage` of `exercises[exerciseIndex]` attributed to `groups[groupIndex]`.
    public struct Link: Equatable {
        public var groupIndex: Int
        public var exerciseIndex: Int
        public var tonnage: Double
    }

    public struct Result: Equatable {
        public var total: Double
        /// Σ of every exercise's planned CNS strain (issue #217); no UI consumer today (see the
        /// type doc) — retained for a planned strain overview.
        public var strainTotal: Double
        public var groups: [GroupSlice]
        public var exercises: [ExerciseSlice]
        public var links: [Link]

        public static let empty = Result(total: 0, strainTotal: 0, groups: [], exercises: [], links: [])
    }

    // MARK: - Planned tonnage

    /// Σ over the exercise's resolved set rows: reps × (1RM range midpoint, else the row's
    /// manual weight). The range exists only for exercises with an effective 1RM — main lifts
    /// and variations, see `OneRepMax`. Always 0 for a non-loaded exercise (see
    /// `SetLoad`) — bodyweight reps/time exercises carry no tonnage and are excluded from the
    /// distribution entirely.
    ///
    /// Takes the already-resolved governing `snapshot` rather than a date + the full snapshot
    /// array — callers looping over many exercises for the same day (`tonnageTotals`) resolve the
    /// snapshot once per day instead of once per exercise. `curves` are the athlete's
    /// `LoadCurves` (issue #734), as for the suggestion.
    public static func plannedTonnage(
        _ exercise: PlannedExercise,
        allMetrics: [Exercise],
        snapshot: StrengthSnapshot?,
        block: TrainingBlock? = nil,
        increment: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard
    ) -> Double {
        guard exercise.effectiveExercise?.isLoaded ?? true else { return 0 }
        let oneRM = exercise.effectiveExercise.flatMap {
            OneRepMax.effective(
                for: $0, allMetrics: allMetrics,
                block: block, snapshot: snapshot
            )
        }
        // The exercise's own step when it has one (issue #510) — same rounding as the suggestion.
        let step = exercise.effectiveExercise?.resolvedWeightStepKg(global: increment) ?? increment
        let curve = curves.curve(for: exercise.effectiveExercise)
        return exercise.resolvedSetPlans.enumerated().reduce(0) { sum, row in
            let (index, plan) = row
            // Issue #1091: a later row at the same RPE is planned lighter, as in the session.
            let range = WeightSuggestion.range(
                oneRM: oneRM, reps: plan.reps, targetRPE: plan.rpe, increment: step, curve: curve,
                priorSets: SetPosition.priorSets(beforeRow: index, of: exercise)
            )
            let weight = range?.mid ?? plan.weight ?? 0
            return sum + Double(plan.reps) * weight
        }
    }

    /// Convenience overload resolving the governing snapshot from `date`/`snapshots` before
    /// delegating to `plannedTonnage(_:allMetrics:snapshot:block:increment:)`.
    public static func plannedTonnage(
        _ exercise: PlannedExercise,
        on date: Date,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        block: TrainingBlock? = nil,
        increment: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard
    ) -> Double {
        plannedTonnage(
            exercise, allMetrics: allMetrics,
            snapshot: PhysiologyResolver.snapshot(for: date, in: snapshots),
            block: block, increment: increment, curves: curves
        )
    }

    // MARK: - Distribution

    /// Aggregates the days' planned tonnage per exercise, splits it across muscle groups via
    /// each exercise's (normalized) shares, folds in each exercise's planned CNS strain, and
    /// orders everything for display: groups by tonnage descending (unassigned last), exercises by
    /// dominant group, then tonnage. Exercises without planned volume *and* without planned strain
    /// are dropped; a strain-only exercise (bodyweight accessory) is kept with `tonnage == 0`.
    /// Muscle groups stay tonnage-only — strain has no muscle-group split. `curves` (issue #734)
    /// only reach the planned tonnage.
    public static func distribution(
        days: [TrainingDay],
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        values: Values = .planned,
        measure: Measure = .tonnage,
        curves: LoadCurves = .standard
    ) -> Result {
        var totals = metricTotals(
            days: days, allMetrics: allMetrics, snapshots: snapshots, increment: increment,
            values: values, measure: measure, curves: curves
        )
        if measure == .hardSets {
            // Hard sets per week: the mean over the weeks in range (issue #506).
            let weeks = Double(weekCount(days: days, values: values))
            totals.tonnageByMetric = totals.tonnageByMetric.mapValues { $0 / weeks }
        }
        let total = totals.tonnageByMetric.values.reduce(0, +)
        let strainTotal = totals.strainByMetric.values.reduce(0, +)
        guard total > 0 || strainTotal > 0 else { return .empty }

        // Shares over the union so a strain-only exercise still resolves a dominant group to stack
        // under; `orderedGroups` still reads tonnage metrics only, so the group column is pure
        // tonnage.
        let metricIds = totals.metricIds
        let sharesByMetric = normalizedShares(metricIds: metricIds, metricById: totals.metricById)
        // What one unit of an exercise's amount counts per group: its share of the tonnage, or —
        // for hard sets — the set credit per muscle (issue #862), which also places the exercise.
        let weightsByMetric = measure == .hardSets
            ? setCredits(metricIds: metricIds, metricById: totals.metricById) : sharesByMetric
        let dominantByMetric = dominantGroups(metricIds: metricIds, sharesByMetric: weightsByMetric)
        let groupTotal = measure == .hardSets
            ? totals.tonnageByMetric.reduce(0) { sum, entry in
                sum + entry.value * (weightsByMetric[entry.key]?.values.reduce(0, +) ?? 0)
            }
            : total
        var groups = orderedGroups(
            tonnageByMetric: totals.tonnageByMetric, sharesByMetric: weightsByMetric, total: groupTotal
        )

        // A strain-only exercise's dominant muscle group may bear no tonnage, so it has no card of
        // its own; it (and any shares-less exercise) stacks under the trailing "No group" bucket.
        // Add that bucket if the tonnage split didn't already produce one.
        let tonnageGroups = Set(groups.compactMap(\.group))
        let needsUnassigned = metricIds.contains { id in
            dominantByMetric[id].map { !tonnageGroups.contains($0) } ?? true
        }
        if needsUnassigned && !groups.contains(where: { $0.group == nil }) {
            groups.append(GroupSlice(group: nil, tonnage: 0, share: 0))
        }
        let groupIndex: [MuscleGroup?: Int] = groups.enumerated()
            .reduce(into: [:]) { $0[$1.element.group] = $1.offset }
        let unassignedIndex = groups.firstIndex { $0.group == nil } ?? (groups.count - 1)

        let exercises = exerciseSlices(
            metricIds: metricIds, totals: totals, dominantByMetric: dominantByMetric,
            groupIndex: groupIndex, unassignedIndex: unassignedIndex
        )
        let links = attributionLinks(exercises: exercises, sharesByMetric: weightsByMetric, groupIndex: groupIndex)
        return Result(
            total: total, strainTotal: strainTotal,
            groups: groups, exercises: exercises, links: links
        )
    }

    /// Per-exercise planned tonnage *and* planned strain across all days, keyed by the library
    /// metric id, alongside the metrics themselves (for name/share lookups downstream). Both maps
    /// hold only positive entries, so `tonnageByMetric.keys` are the tonnage-bearing exercises and
    /// `strainByMetric.keys` the strain-bearing ones — an exercise may be in one, the other, or
    /// both (see the type doc).
    private struct MetricTotals {
        var tonnageByMetric: [UUID: Double] = [:]
        var strainByMetric: [UUID: Double] = [:]
        var metricById: [UUID: Exercise] = [:]

        /// The tonnage ∪ strain exercise union — every exercise the distribution shows.
        var metricIds: Set<UUID> { Set(tonnageByMetric.keys).union(strainByMetric.keys) }
    }

    /// Folds tonnage and strain into a single day×exercise traversal (perf, issue #110).
    ///
    /// Resolves each day's governing snapshot ONCE (day dates differ, so the resolution can't be
    /// hoisted above the day loop) rather than once per exercise on that day. In `.actual` mode
    /// (issue #256) the snapshot is unused — `PlannedExercise.tonnage` sums the already-logged
    /// weights directly — but stays resolved for `.planned`'s unchanged behavior; actual mode
    /// contributes no strain (no "actual strain" concept exists).
    private static func metricTotals( // swiftlint:disable:this function_parameter_count
        days: [TrainingDay],
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double,
        values: Values,
        measure: Measure,
        curves: LoadCurves
    ) -> MetricTotals {
        var totals = MetricTotals()
        for day in days {
            let snapshot = values == .planned && measure == .tonnage
                ? PhysiologyResolver.snapshot(for: day.date, in: snapshots) : nil
            for exercise in day.sortedExercises {
                guard let metric = exercise.effectiveExercise else { continue }
                let tonnage: Double
                let strain: Double
                switch (measure, values) {
                case (.hardSets, .planned):
                    tonnage = plannedHardSets(exercise)
                    strain = 0
                case (.hardSets, .actual):
                    // Completed days only, the same days `weekCount` counts as weeks — a running
                    // session must not pile its sets onto the finished weeks.
                    tonnage = day.status == .completed ? actualHardSets(exercise) : 0
                    strain = 0
                case (.tonnage, .planned):
                    tonnage = plannedTonnage(
                        exercise,
                        allMetrics: allMetrics, snapshot: snapshot,
                        block: day.cycle?.block, increment: increment, curves: curves
                    )
                    strain = Strain.plannedStrain(exercise, allMetrics: allMetrics)
                case (.tonnage, .actual):
                    tonnage = exercise.tonnage
                    strain = 0
                }
                guard tonnage > 0 || strain > 0 else { continue }
                if tonnage > 0 { totals.tonnageByMetric[metric.id, default: 0] += tonnage }
                if strain > 0 { totals.strainByMetric[metric.id, default: 0] += strain }
                totals.metricById[metric.id] = metric
            }
        }
        return totals
    }

    // MARK: - Hard sets (issue #506)

    /// Planned hard sets of one slot: resolved set rows with a target RPE ≥ `hardSetMinimumRPE`.
    /// A gym-added slot (no plan rows) plans none.
    static func plannedHardSets(_ exercise: PlannedExercise) -> Double {
        Double(exercise.resolvedSetPlans.filter { $0.rpe >= hardSetMinimumRPE }.count)
    }

    /// Performed hard sets of one slot: a performed set with a logged RPE ≥ `hardSetMinimumRPE`,
    /// or — without a logged RPE — one whose planned row targets RPE ≥ `hardSetMinimumRPE`. An extra
    /// set beyond the plan takes the slot's last planned row (issue #919), the rule the MCP server's
    /// `weekly_series` reads from the export, which lists that row last. A gym-added slot has no
    /// plan to fall back to.
    static func actualHardSets(_ exercise: PlannedExercise) -> Double {
        let plans = exercise.resolvedSetPlans
        let hard = exercise.performedSets.filter { set in
            (countedRPE(of: set, plans: plans) ?? 0) >= hardSetMinimumRPE
        }
        return Double(hard.count)
    }

    /// The RPE a done set counts with: its logged one, else its planned row's, an extra set the
    /// slot's last row's (issue #919); nil for a gym-added slot without a plan. The one rule
    /// behind every performed hard set (`actualHardSets`, `BlockSystemicLoad`).
    static func countedRPE(of set: LoggedSet, plans: [SetPlan]) -> Double? {
        if let rpe = set.rpe, rpe > 0 { return rpe }
        guard let last = plans.last else { return nil }
        // The row's place in the plan, which a set deleted before it doesn't shift (review 17).
        let plan = plans.indices.contains(set.planIndex) ? plans[set.planIndex] : last
        return plan.rpe > 0 ? plan.rpe : nil
    }

    /// The weeks the hard-set mean runs over — one cycle is one week in a block. Planned: the
    /// distinct cycles holding a strength day with planned sets; actual: the distinct cycles
    /// holding a completed strength day, so a block still running is not diluted by weeks that
    /// haven't happened yet. Never below 1.
    static func weekCount(days: [TrainingDay], values: Values) -> Int {
        let counted = days.filter { day in
            guard !day.isCycling else { return false }
            switch values {
            case .planned: return day.exercises.contains { $0.plannedSets > 0 }
            case .actual: return day.status == .completed
            }
        }
        return max(1, Set(counted.map { $0.cycle?.id }).count)
    }

    /// Each exercise's dominant muscle group (largest share, `rank` tie-break) — absent when the
    /// exercise has no shares. Stored non-optionally (`[UUID: MuscleGroup]`) so that a nil dominant
    /// is a *missing* key rather than an assigned-nil that Swift would silently drop.
    private static func dominantGroups(
        metricIds: Set<UUID>,
        sharesByMetric: [UUID: [MuscleGroup?: Double]]
    ) -> [UUID: MuscleGroup] {
        metricIds.reduce(into: [:]) { result, metricId in
            let dominant = sharesByMetric[metricId]?
                .max { ($0.value, rank($0.key)) < ($1.value, rank($1.key)) }
                .flatMap(\.key)
            if let dominant { result[metricId] = dominant }
        }
    }

    /// Exercises (the tonnage ∪ strain union) under their dominant group, heaviest-first within it.
    /// An exercise whose dominant group has no tonnage card — or which has no shares — falls to
    /// `unassignedIndex` (the "No group" bucket).
    private static func exerciseSlices(
        metricIds: Set<UUID>,
        totals: MetricTotals,
        dominantByMetric: [UUID: MuscleGroup],
        groupIndex: [MuscleGroup?: Int],
        unassignedIndex: Int
    ) -> [ExerciseSlice] {
        metricIds
            .map { metricId in
                let dominant = dominantByMetric[metricId]
                return ExerciseSlice(
                    exerciseId: metricId,
                    name: totals.metricById[metricId]?.name ?? "—",
                    tonnage: totals.tonnageByMetric[metricId] ?? 0,
                    strain: totals.strainByMetric[metricId] ?? 0,
                    groupIndex: dominant.flatMap { groupIndex[$0] } ?? unassignedIndex
                )
            }
            .sorted { ($0.groupIndex, $1.tonnage, $0.name) < ($1.groupIndex, $0.tonnage, $1.name) }
    }

    /// The group→exercise attribution links `MuscleGroupBreakdown` reads: one per (exercise,
    /// group) pair the exercise's shares touch. Strain-only exercises (`tonnage == 0`) get no
    /// link — they carry no tonnage to attribute to any group.
    private static func attributionLinks(
        exercises: [ExerciseSlice],
        sharesByMetric: [UUID: [MuscleGroup?: Double]],
        groupIndex: [MuscleGroup?: Int]
    ) -> [Link] {
        var links: [Link] = []
        for (exerciseIdx, slice) in exercises.enumerated() {
            guard slice.tonnage > 0 else { continue }
            for (group, share) in sharesByMetric[slice.exerciseId] ?? [:] {
                guard let groupIdx = groupIndex[group] else { continue }
                links.append(Link(
                    groupIndex: groupIdx, exerciseIndex: exerciseIdx,
                    tonnage: slice.tonnage * share
                ))
            }
        }
        links.sort { ($0.exerciseIndex, $0.groupIndex) < ($1.exerciseIndex, $1.groupIndex) }
        return links
    }

    /// Normalized shares per exercise; no/zero shares ⇒ the unassigned bucket (group nil).
    private static func normalizedShares(
        metricIds: Set<UUID>,
        metricById: [UUID: Exercise]
    ) -> [UUID: [MuscleGroup?: Double]] {
        metricIds.reduce(into: [:]) { result, metricId in
            let raw = metricById[metricId]?.muscleShares.filter { $0.value > 0 } ?? [:]
            let sum = raw.values.reduce(0, +)
            result[metricId] = sum > 0
                ? raw.reduce(into: [:]) { $0[$1.key] = $1.value / sum }
                : [nil: 1]
        }
    }

    /// Issue #862: each exercise's hard-set credit per muscle (`MuscleSetCredit.credits(for:)`,
    /// with the catalog's direct muscles for a built-in); no shares ⇒ the unassigned bucket.
    private static func setCredits(
        metricIds: Set<UUID>,
        metricById: [UUID: Exercise]
    ) -> [UUID: [MuscleGroup?: Double]] {
        metricIds.reduce(into: [:]) { result, metricId in
            let credits = metricById[metricId].map(MuscleSetCredit.credits(for:)) ?? [:]
            result[metricId] = credits.isEmpty
                ? [nil: 1]
                : credits.reduce(into: [:]) { $0[$1.key] = $1.value }
        }
    }

    /// Group slices heaviest-first, the unassigned bucket always last.
    private static func orderedGroups(
        tonnageByMetric: [UUID: Double],
        sharesByMetric: [UUID: [MuscleGroup?: Double]],
        total: Double
    ) -> [GroupSlice] {
        var groupTonnage: [MuscleGroup?: Double] = [:]
        for (metricId, tonnage) in tonnageByMetric {
            for (group, share) in sharesByMetric[metricId] ?? [:] {
                groupTonnage[group, default: 0] += tonnage * share
            }
        }
        return groupTonnage
            .map { GroupSlice(group: $0.key, tonnage: $0.value, share: $0.value / total) }
            .sorted {
                switch ($0.group, $1.group) {
                case (nil, _): false
                case (_, nil): true
                default: ($0.tonnage, rank($0.group)) > ($1.tonnage, rank($1.group))
                }
            }
    }

    /// Deterministic tie-break when two groups hold equal shares (e.g. 50/50 splits):
    /// the `MuscleGroup` declaration order, nil last.
    private static func rank(_ group: MuscleGroup?) -> Int {
        guard let group else { return Int.min }
        return -(MuscleGroup.allCases.firstIndex(of: group) ?? 0)
    }
}
