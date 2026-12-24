import Foundation

/// Per-exercise plan-vs-actual trend across a block — the Statistics screen's Exercise segment
/// (issue #416): for one chosen exercise, one point per day it appears on (planned or logged),
/// each carrying that day's top-set plan alongside what was actually performed. This walks a single
/// exercise's own sets so the athlete can see its own weight/RPE/reps/duration trajectory,
/// including the estimated-1RM read the in-session celebration is built on (both only from sets
/// passing `OneRepMax.isReliableEstimate`, issue #503).
///
/// A "top set" — planned or actual — is the FIRST pooled set (slot order, then set order) with the
/// highest ranking measurement for that exercise's axes (weight if loaded, else duration for a
/// `.time` target, else reps; the same rule `LoggedSet.isSkipped` uses). The one departure from
/// that mirror is a bodyweight + weight exercise (issue #430): its set counts as performed on
/// reps, but the top set is the first one with the highest ADDED weight, then the most reps — so a
/// BW-only day (all added weights 0) falls back to reps. Ties never go to the higher RPE (issue
/// #504): at 5×5 with one weight that picked the last, most tired set, so week over week the chart
/// compared fatigue instead of performance. The actual top set is therefore the **first working
/// set** (with top set + backoff sets, the top set itself), and its RPE is reported as
/// `firstWorkingSetRPE` next to the day's `lastSetRPE`. Two slots on the same day referencing the
/// same effective exercise (a rare but legal plan shape) pool into one point rather than
/// producing two.
///
/// MainActor-isolated by the project default since `options`/`points` read `@Model` objects
/// (mirrors `TonnageDistribution`); the maths itself is pure.
public enum LiftProgression {

    /// Which value axis a chart plots — `LiftOption.charts` picks the subset relevant to an
    /// exercise's `SetTarget`/`SetLoad` combination.
    public enum Chart: Hashable, Sendable {
        case estimatedOneRM, rpe, weight, addedWeight, reps, duration
    }

    /// One exercise selectable in the Exercise segment's picker.
    public struct LiftOption: Identifiable, Equatable {
        /// The effective `Exercise.id` every pooled slot shares.
        public let id: UUID
        public let name: String
        public let isMainLift: Bool
        /// Σ `plannedSets` across every slot in the block that resolves to this exercise.
        public let plannedSets: Int
        public let target: SetTarget
        public let load: SetLoad

        public init(
            id: UUID, name: String, isMainLift: Bool, plannedSets: Int,
            target: SetTarget, load: SetLoad
        ) {
            self.id = id
            self.name = name
            self.isMainLift = isMainLift
            self.plannedSets = plannedSets
            self.target = target
            self.load = load
        }

        /// The charts this exercise's axes support, in display order. A `.time` target (loaded or
        /// bodyweight — a held plank and a weighted hold both count seconds, not reps) shows RPE
        /// and hold duration; bodyweight reps show RPE and reps; loaded reps additionally lead
        /// with the estimated-1RM read and a top-set weight chart; bodyweight + weight (issue
        /// #430) shows RPE, a top-set added-weight chart and reps — no 1RM read.
        public var charts: [Chart] {
            switch (target, load) {
            case (.time, _):
                return [.rpe, .duration]
            case (.reps, .bodyweight):
                return [.rpe, .reps]
            case (.reps, .bodyweightPlus):
                return [.rpe, .addedWeight, .reps]
            case (.reps, .loaded):
                return [.estimatedOneRM, .rpe, .weight, .reps]
            }
        }
    }

    /// One day's plan-vs-actual reading for the chosen exercise. `index` is this point's 0-based
    /// position in the array `points(...)` returns — the x-value every chart plots against, so a
    /// day without the exercise leaves no gap in the x-axis. A field is nil when that value isn't
    /// worth showing (unplanned, unrated, unlogged) — never zero.
    public struct LiftPoint: Identifiable, Equatable {
        /// The originating `TrainingDay.id`.
        public let id: UUID
        public let index: Int
        public let date: Date
        public let cycleID: UUID?
        /// Raw cycle name — may be empty; the view falls back to "Week \(cycleNumber)".
        public let cycleName: String
        /// 1-based position of this point's cycle in `block.sortedCycles`.
        public let cycleNumber: Int
        public let status: TrainingDayStatus

        /// The planned RPE of the planned top set (the first planned set at the top weight).
        public var plannedRPE: Double?
        /// RPE of the first working set: the first performed set at the day's top weight (issue
        /// #504) — the day's form, comparable week over week. Also the set `actualWeight`/
        /// `actualReps` come from.
        public var firstWorkingSetRPE: Double?
        /// RPE of the day's last performed set that carries one (slot order, then set order) — the
        /// fatigue at the end. Equals `firstWorkingSetRPE` when only one set was performed.
        public var lastSetRPE: Double?
        public var plannedWeight: Double?
        public var plannedWeightMin: Double?
        public var plannedWeightMax: Double?
        public var actualWeight: Double?
        public var plannedReps: Int?
        public var actualReps: Int?
        public var plannedDuration: Double?
        public var actualDuration: Double?
        /// The working 1RM the day's plan was built against (`OneRepMax.effective`, block-aware).
        /// Set on every point — planned or logged — for a loaded exercise; nil for bodyweight/time.
        public var workingOneRM: Double?
        /// Max `OneRepMax.estimated` over the day's performed sets that pass
        /// `OneRepMax.isReliableEstimate` (RPE ≥ 7, at most 8 reps; issue #503); nil unless the day
        /// is completed, loaded, and at least one performed set qualifies — no weak estimate from
        /// an easy or long set stands in for a missing one.
        public var estimatedOneRM: Double?
        /// True when any performed set that day cleared `OneRepMax.newRecord` against the
        /// athlete's tracked max at the time — the same test the in-session celebration uses.
        /// Usually agrees with a celebration the athlete saw live; the one known gap is two
        /// training sessions on the same calendar day (see `recordBaseline`'s doc comment).
        public var isRecord: Bool

        public init(
            id: UUID, index: Int, date: Date, cycleID: UUID?, cycleName: String, cycleNumber: Int,
            status: TrainingDayStatus, plannedRPE: Double? = nil,
            firstWorkingSetRPE: Double? = nil, lastSetRPE: Double? = nil,
            plannedWeight: Double? = nil, plannedWeightMin: Double? = nil,
            plannedWeightMax: Double? = nil, actualWeight: Double? = nil,
            plannedReps: Int? = nil, actualReps: Int? = nil,
            plannedDuration: Double? = nil, actualDuration: Double? = nil,
            workingOneRM: Double? = nil, estimatedOneRM: Double? = nil, isRecord: Bool = false
        ) {
            self.id = id
            self.index = index
            self.date = date
            self.cycleID = cycleID
            self.cycleName = cycleName
            self.cycleNumber = cycleNumber
            self.status = status
            self.plannedRPE = plannedRPE
            self.firstWorkingSetRPE = firstWorkingSetRPE
            self.lastSetRPE = lastSetRPE
            self.plannedWeight = plannedWeight
            self.plannedWeightMin = plannedWeightMin
            self.plannedWeightMax = plannedWeightMax
            self.actualWeight = actualWeight
            self.plannedReps = plannedReps
            self.actualReps = actualReps
            self.plannedDuration = plannedDuration
            self.actualDuration = actualDuration
            self.workingOneRM = workingOneRM
            self.estimatedOneRM = estimatedOneRM
            self.isRecord = isRecord
        }
    }

    /// Counts of logged points against their planned band/value — the VoiceOver summary's source
    /// (issue #416: no visible textual read-out, chart accessibility values only).
    public struct Comparison: Equatable {
        public var above: Int
        public var onPlan: Int
        public var below: Int

        public init(above: Int, onPlan: Int, below: Int) {
            self.above = above
            self.onPlan = onPlan
            self.below = below
        }
    }

    // MARK: - Options

    /// Every distinct exercise planned anywhere in the block, pooling slots that share an
    /// effective exercise (a substituted slot counts for the substitute, never the displaced
    /// planned exercise). Ordered main lifts first, then by descending planned-set count, then
    /// name, with the id as a final deterministic tie-break.
    public static func options(in block: TrainingBlock) -> [LiftOption] {
        var slotsByID: [UUID: [PlannedExercise]] = [:]
        var order: [UUID] = []
        for day in block.allDays {
            for slot in day.sortedExercises {
                guard let metric = slot.effectiveExercise else { continue }
                if slotsByID[metric.id] == nil { order.append(metric.id) }
                slotsByID[metric.id, default: []].append(slot)
            }
        }
        let options: [LiftOption] = order.compactMap { id in
            guard let slots = slotsByID[id], let metric = slots.first?.effectiveExercise else { return nil }
            let plannedSets = slots.reduce(0) { $0 + $1.plannedSets }
            return LiftOption(
                id: metric.id, name: metric.name, isMainLift: metric.kind == .mainLift,
                plannedSets: plannedSets, target: metric.target, load: metric.load
            )
        }
        return options.sorted { lhs, rhs in
            if lhs.isMainLift != rhs.isMainLift { return lhs.isMainLift && !rhs.isMainLift }
            if lhs.plannedSets != rhs.plannedSets { return lhs.plannedSets > rhs.plannedSets }
            let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// The main lifts that carry an estimated-1RM read (loaded reps), in `options` order — the
    /// Statistics screen's e1RM segment (issue #504), which charts one e1RM line per main lift.
    public static func oneRMOptions(in block: TrainingBlock) -> [LiftOption] {
        options(in: block).filter { $0.isMainLift && $0.charts.contains(.estimatedOneRM) }
    }

    /// The selected option if it's still available, else the first: a stale or absent
    /// selection never points at nothing.
    public static func resolve(selected: UUID?, in options: [LiftOption]) -> LiftOption? {
        if let selected, let match = options.first(where: { $0.id == selected }) {
            return match
        }
        return options.first
    }

    // MARK: - Points

    /// One point per day the exercise appears on, in `block.allDays` order. Planned values are
    /// resolved from every matching slot's `resolvedSetPlans` regardless of day status; actual
    /// values only populate for a `.completed` day. `increment`/`oneRMIncrement` mirror
    /// `WeightUnitPreference`'s effective/1RM steps. `calendar` governs the same-calendar-day
    /// checks the record test (`recordBaseline`) makes; defaults to `.current`, overridable so
    /// tests can pin it. `curves` are the athlete's `LoadCurves` (issue #734): the planned weights,
    /// the e1RM and the record test read them.
    public static func points(
        in block: TrainingBlock,
        exerciseID: UUID,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        calendar: Calendar = .current
    ) -> [LiftPoint] {
        points(
            in: block, exerciseID: exerciseID, allMetrics: allMetrics,
            sources: RecordSources(snapshots: snapshots, curves: curves, calendar: calendar),
            increment: increment, oneRMIncrement: oneRMIncrement
        )
    }

    /// `points(in:exerciseID:allMetrics:snapshots:…)` with the record test's sources handed in, for
    /// a caller that asks for many lifts and blocks in one pass (the export's weekly series).
    static func points(
        in block: TrainingBlock, exerciseID: UUID, allMetrics: [Exercise], sources: RecordSources,
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement
    ) -> [LiftPoint] {
        let timeline = sources.timeline
        var cycleNumberByID: [UUID: Int] = [:]
        for (offset, cycle) in block.sortedCycles.enumerated() {
            cycleNumberByID[cycle.id] = offset + 1
        }

        var result: [LiftPoint] = []
        for day in block.allDays {
            let slots = day.sortedExercises.filter { $0.effectiveExercise?.id == exerciseID }
            guard !slots.isEmpty, let metric = slots.first?.effectiveExercise else { continue }

            let isLoaded = metric.isLoaded
            let target = metric.target
            // A closed block is history: a 1RM entered after its day never applied to it (data
            // review M2), so no fallback to the earliest entry, as a running block gets.
            let snapshot = block.isClosed == true
                ? timeline.snapshot(onOrBefore: day.date)
                : timeline.snapshot(for: day.date)
            let working = isLoaded
                ? OneRepMax.effective(for: metric, allMetrics: allMetrics, block: block, snapshot: snapshot)
                : nil

            var point = LiftPoint(
                id: day.id, index: result.count, date: day.date,
                cycleID: day.cycle?.id, cycleName: day.cycle?.name ?? "",
                cycleNumber: day.cycle.flatMap { cycleNumberByID[$0.id] } ?? 0,
                status: day.status
            )
            point.workingOneRM = working

            let axis = LiftAxis(load: metric.load, target: target, curve: sources.curves.curve(for: metric))
            // The exercise's own step when it has one (issue #510), for plan and record alike.
            let step = metric.resolvedWeightStepKg(global: increment)
            applyPlannedTopSet(to: &point, slots: slots, axis: axis, working: working, increment: step)
            if day.status == .completed {
                applyActual(
                    to: &point, slots: slots, axis: axis, metric: metric,
                    context: RecordContext(
                        allMetrics: allMetrics, timeline: timeline, estimate: sources.estimate(for: metric),
                        increment: step, oneRMIncrement: oneRMIncrement, calendar: sources.calendar,
                        testsRecords: sources.testsRecords
                    )
                )
            }
            result.append(point)
        }
        return result
    }

    /// An exercise's load/target axes, bundled since every pooling/ranking helper below needs
    /// both together — keeps their parameter lists within `function_parameter_count`'s limit.
    struct LiftAxis {
        let load: SetLoad
        let target: SetTarget
        /// The exercise's load curve (issue #734): its planned weights and e1RM read it.
        var curve: LoadCurve = .standard

        var isLoaded: Bool { load == .loaded }
        /// Bodyweight + weight (issue #430): weight is the optional added weight.
        var isAddedWeight: Bool { load.isAddedWeight }
    }

    /// One pooled resolved plan row, position-tagged for the tie-break rule.
    private struct PooledPlan {
        let plan: SetPlan
        let index: Int
        /// Resolved planned weight for a loaded exercise (1RM-range midpoint, else the manual
        /// weight); the manual added weight (0 when unset) for a bodyweight + weight exercise;
        /// nil otherwise.
        let weight: Double?
        /// The 1RM-derived range behind `weight`, when one was resolvable — nil when `weight`
        /// fell back to the manual value (no working 1RM).
        let range: WeightSuggestion.Range?
        /// What the row ranks by: `weight` as a fresh set (issue #1091). A row planned at a rising
        /// RPE to keep the weight (5 @ 7, 5 @ 7.5, 5 @ 8) stays the top set at its RPE, while
        /// `weight` is what it is planned at after the sets before it.
        let rankWeight: Double?
    }

    /// Resolves the day's planned top set across every matching slot and fills the plan-side
    /// fields of `point`. `workingOneRM` is filled by the caller regardless of this — it applies
    /// to every point, planned or logged.
    private static func applyPlannedTopSet(
        to point: inout LiftPoint,
        slots: [PlannedExercise],
        axis: LiftAxis,
        working: Double?,
        increment: Double
    ) {
        var pooled: [PooledPlan] = []
        var index = 0
        for slot in slots {
            for (row, plan) in slot.resolvedSetPlans.enumerated() {
                let position = (index: index, priorSets: SetPosition.priorSets(beforeRow: row, of: slot))
                pooled.append(pooledPlan(plan, at: position, axis: axis, working: working, increment: increment))
                index += 1
            }
        }
        guard let top = pooled.min(by: { isBetterPlan($0, $1, axis: axis) }) else { return }

        if top.plan.rpe > 0 { point.plannedRPE = top.plan.rpe }
        if top.plan.reps > 0 { point.plannedReps = top.plan.reps }
        if let duration = top.plan.durationSeconds, duration > 0 { point.plannedDuration = duration }
        if axis.isLoaded, let weight = top.weight, weight > 0 {
            point.plannedWeight = weight
            if let range = top.range {
                point.plannedWeightMin = range.min
                point.plannedWeightMax = range.max
            }
        } else if axis.isAddedWeight, top.plan.reps > 0 {
            // Plotted even at 0 (a BW-only plan) so the added-weight line shows the zero baseline.
            point.plannedWeight = top.weight ?? 0
        }
    }

    /// One planned row with its weight resolved per `PooledPlan.weight`'s rule for the axis:
    /// `position` is its pooled index and the sets of the lift before it that day.
    private static func pooledPlan(
        _ plan: SetPlan, at position: (index: Int, priorSets: Int), axis: LiftAxis, working: Double?,
        increment: Double
    ) -> PooledPlan {
        let index = position.index
        let priorSets = position.priorSets
        if axis.isLoaded {
            let range = WeightSuggestion.range(
                oneRM: working, reps: plan.reps, targetRPE: plan.rpe, increment: increment, curve: axis.curve,
                priorSets: priorSets
            )
            let fresh = WeightSuggestion.range(
                oneRM: working, reps: plan.reps, targetRPE: plan.rpe, increment: increment, curve: axis.curve
            )
            return PooledPlan(
                plan: plan, index: index, weight: range?.mid ?? plan.weight, range: range,
                rankWeight: fresh?.mid ?? plan.weight
            )
        }
        if axis.isAddedWeight {
            let weight = plan.weight ?? 0
            return PooledPlan(plan: plan, index: index, weight: weight, range: nil, rankWeight: weight)
        }
        return PooledPlan(plan: plan, index: index, weight: nil, range: nil, rankWeight: nil)
    }

    /// True when `lhs` outranks `rhs` for "planned top set": higher ranking measurement, then
    /// (bodyweight + weight only) more reps, then lower pooled index — never the RPE (issue #504,
    /// see the type's doc comment). Passed to `min(by:)` so the best-ranked element sorts first
    /// (see `firstWorkingSet` for the actual-set counterpart).
    private static func isBetterPlan(_ lhs: PooledPlan, _ rhs: PooledPlan, axis: LiftAxis) -> Bool {
        let lhsMeasurement = plannedMeasurement(lhs, axis: axis)
        let rhsMeasurement = plannedMeasurement(rhs, axis: axis)
        if lhsMeasurement != rhsMeasurement { return lhsMeasurement > rhsMeasurement }
        let lhsSecondary = axis.isAddedWeight ? Double(lhs.plan.reps) : 0
        let rhsSecondary = axis.isAddedWeight ? Double(rhs.plan.reps) : 0
        if lhsSecondary != rhsSecondary { return lhsSecondary > rhsSecondary }
        return lhs.index < rhs.index
    }

    /// The ranking measurement for a planned row — mirrors `LoggedSet.isSkipped`'s rule: weight
    /// when loaded, else duration for a `.time` target, else reps. Bodyweight + weight (issue
    /// #430) departs from the mirror: it ranks on the added weight (reps break ties, see
    /// `isBetterPlan`), though a set still counts as performed on reps.
    private static func plannedMeasurement(_ pooled: PooledPlan, axis: LiftAxis) -> Double {
        if axis.isLoaded || axis.isAddedWeight { return pooled.rankWeight ?? 0 }
        if axis.target == .time { return pooled.plan.durationSeconds ?? 0 }
        return Double(pooled.plan.reps)
    }

    /// Resolves the day's actual top set (only called for `.completed` days) across every
    /// matching slot's performed sets, and fills the actual-side fields plus `estimatedOneRM`/
    /// `isRecord`.
    private static func applyActual(
        to point: inout LiftPoint,
        slots: [PlannedExercise],
        axis: LiftAxis,
        metric: Exercise,
        context: RecordContext
    ) {
        let performed = slots.flatMap(\.performedSets)
        if let top = firstWorkingSet(of: performed, axis: axis) {
            if axis.isLoaded, top.weight > 0 {
                point.actualWeight = top.weight
            } else if axis.isAddedWeight {
                point.actualWeight = top.weight // 0 = bodyweight only; still plotted
            }
            if top.reps > 0 { point.actualReps = top.reps }
            if axis.target == .time, let duration = top.durationSeconds, duration > 0 {
                point.actualDuration = duration
            }
            if let rpe = top.rpe, rpe > 0 { point.firstWorkingSetRPE = rpe }
        }
        if let rpe = performed.last(where: { ($0.rpe ?? 0) > 0 })?.rpe { point.lastSetRPE = rpe }

        guard axis.isLoaded else { return }
        let ratedSets = performed.compactMap { set -> (LoggedSet, Double)? in
            guard let rpe = set.rpe, rpe > 0 else { return nil }
            return (set, rpe)
        }
        point.estimatedOneRM = estimatedOneRM(of: ratedSets, curve: axis.curve)

        let fallbackDate = point.date
        point.isRecord = ratedSets.contains { set, rpe in
            isRecord(set: set, rpe: rpe, metric: metric, fallbackDate: fallbackDate, context: context)
        }
    }

    /// The max `OneRepMax.estimated` over rated performed sets (set + its logged RPE) that pass
    /// `OneRepMax.isReliableEstimate` (issue #503); nil when none qualifies. Shared with
    /// `ExerciseHistory`. Read with the exercise's `curve` (issue #734).
    static func estimatedOneRM(of rated: [(LoggedSet, Double)], curve: LoadCurve = .standard) -> Double? {
        rated
            .filter { OneRepMax.isReliableEstimate(reps: $0.0.reps, rpe: $0.1) }
            .compactMap { OneRepMax.estimated(weight: $0.0.weight, reps: $0.0.reps, rpe: $0.1, curve: curve) }
            .max()
    }

    /// The "actual top set" of `performed` (already in pooled order: slot order, then set order):
    /// the first set with the highest ranking measurement, then (bodyweight + weight only) the
    /// most reps. Never decided by RPE (issue #504) — this is the day's first working set. nil
    /// when `performed` is empty. Shared with `ExerciseHistory`.
    static func firstWorkingSet(of performed: [LoggedSet], axis: LiftAxis) -> LoggedSet? {
        var best: LoggedSet?
        var bestRank: (Double, Double) = (0, 0)
        for set in performed {
            let rank = (actualMeasurement(set, axis: axis), axis.isAddedWeight ? Double(set.reps) : 0)
            // Strictly greater only, so the earliest of equally ranked sets wins.
            if best == nil || rank > bestRank {
                best = set
                bestRank = rank
            }
        }
        return best
    }

    /// The ranking measurement for a performed set — same rule as `plannedMeasurement`/
    /// `LoggedSet.isSkipped`.
    static func actualMeasurement(_ set: LoggedSet, axis: LiftAxis) -> Double {
        if axis.isLoaded || axis.isAddedWeight { return set.weight }
        if axis.target == .time { return set.durationSeconds ?? 0 }
        return Double(set.reps)
    }

    // MARK: - Runs, today marker, VoiceOver comparison

    /// Splits `points` into contiguous runs where `hasValue` holds — the chart draws one line per
    /// run so a point without a value produces a real gap.
    public static func runs(of points: [LiftPoint], where hasValue: (LiftPoint) -> Bool) -> [[LiftPoint]] {
        var runs: [[LiftPoint]] = []
        var current: [LiftPoint] = []
        for point in points {
            if hasValue(point) {
                current.append(point)
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    /// The x-position of a "Today" rule mark: half a step before the first point dated today or
    /// later. nil when every point is already past (nothing upcoming to mark) or when the very
    /// first point is today-or-later (nothing past to separate it from).
    public static func todayMarker(
        in points: [LiftPoint], now: Date = Date(), calendar: Calendar = .current
    ) -> Double? {
        let startOfToday = calendar.startOfDay(for: now)
        guard let firstUpcoming = points.firstIndex(where: { $0.date >= startOfToday }) else { return nil }
        guard firstUpcoming > 0 else { return nil }
        return Double(firstUpcoming) - 0.5
    }

    /// Counts logged points against their planned band/value, for the chart's VoiceOver summary.
    /// Only points where both a plan and an actual exist are counted.
    public static func comparison(
        of points: [LiftPoint],
        planned: (LiftPoint) -> ClosedRange<Double>?,
        actual: (LiftPoint) -> Double?
    ) -> Comparison {
        var above = 0
        var onPlan = 0
        var below = 0
        for point in points {
            guard let range = planned(point), let actualValue = actual(point) else { continue }
            if actualValue > range.upperBound {
                above += 1
            } else if actualValue < range.lowerBound {
                below += 1
            } else {
                onPlan += 1
            }
        }
        return Comparison(above: above, onPlan: onPlan, below: below)
    }
}
