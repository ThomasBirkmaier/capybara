import Foundation

/// Plan-vs-actual comparison (issue #274): how closely the athlete's logged sets tracked what
/// was planned, over a block's **resolved** days (`.completed`/`.skipped` — a mid-block athlete
/// isn't penalized for days that haven't happened yet). Four figures: plan completion (how much
/// of the plan got done), extra work (gym-added exercises/sets beyond the plan), sets with full
/// reps ("x of y sets") and the RPE deviation in RPE points, overall and per main lift.
///
/// Issue #505: the RPE deviation used to be a tonnage-weighted mean of `(actual − plan) / plan`,
/// shown as a percentage. RPE counts reps in reserve and is no ratio scale, so "+12 %" for RPE 9
/// instead of 8 meant nothing. It is now the plain mean of `actual − plan` per set, in RPE points.
/// The relative reps deviation gave way to a count of sets that reached their planned reps.
///
/// A `.skipped` day still counts its full plan toward the completion denominator (it was
/// scheduled and didn't happen) but contributes nothing to actuals — no performed sets, no
/// extra work, no reps/RPE pairs.
///
/// MainActor-isolated by the project default since `summary(days:)` reads `@Model` objects
/// (mirrors `TonnageDistribution`); the maths itself is pure.
public enum PlanAdherence {

    /// Block-level (or day-scoped, see `DayBreakdown`) adherence figures.
    public struct Summary: Equatable {
        /// (performed planned sets) ÷ (planned sets) over the resolved days; nil when nothing was
        /// planned on any resolved day.
        public var planCompletion: Double?
        /// Count of gym-added slots (`plannedSets == 0`) with ≥ 1 performed set — counted once per
        /// slot regardless of how many sets it carries.
        public var extraExercises: Int
        /// Count of performed sets beyond `plannedSets` on slots that DID carry a plan; a gym-added
        /// slot's sets are never double-counted here (see `extraExercises`).
        public var extraSets: Int
        /// Performed planned sets that reached their planned reps (`actual ≥ plan`), out of
        /// `repsComparedSets`.
        public var fullRepsSets: Int
        /// Performed planned sets with a rep target to compare against: `plan.reps > 0`, and not
        /// an AMRAP row (issue #408: an open-ended set has no rep target to fall short of, though
        /// it still counts for completion and RPE). 0 ⇒ nothing to show.
        public var repsComparedSets: Int
        /// Signed mean of `actual RPE − planned RPE` in RPE points, one vote per set (never
        /// weighted by tonnage), over eligible pairs (`plan.rpe > 0` and a logged actual RPE > 0).
        /// +0.5 = on average half an RPE point harder than planned. Nil when no pair is eligible.
        public var rpeDeviation: Double?
        /// The same RPE deviation per main lift (`kind == .mainLift`, the effective exercise of the
        /// slot), main lifts with at least one eligible pair only, ordered by name.
        public var mainLifts: [LiftDeviation]
        /// One entry per resolved day, date-ordered, each carrying the same figures scoped to that
        /// single day.
        public var days: [DayBreakdown]

        public static let empty = Summary(
            planCompletion: nil, extraExercises: 0, extraSets: 0,
            fullRepsSets: 0, repsComparedSets: 0, rpeDeviation: nil, mainLifts: [], days: []
        )
    }

    /// One main lift's RPE deviation over the block (issue #505).
    public struct LiftDeviation: Equatable, Identifiable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        /// Signed mean of `actual − planned` RPE in points over `ratedSets`.
        public var rpeDeviation: Double
        /// How many set pairs the mean is taken over.
        public var ratedSets: Int
    }

    /// One resolved day's figures — same shape/rules as `Summary`, scoped to that day alone.
    public struct DayBreakdown: Equatable {
        public var dayID: UUID
        public var date: Date
        public var status: TrainingDayStatus
        /// The day's cycle (issue #296) — nil only in the defensive case of a day with no cycle,
        /// which should not occur (every day belongs to a cycle; the root cycle is never
        /// deletable). Lets a drill-down view group rows by cycle.
        public var cycleID: UUID?
        /// Raw `cycle.name` (possibly empty), nil alongside `cycleID`. Display sites apply the
        /// app-wide `name.isEmpty ? "Week" : name` fallback themselves, same as everywhere else
        /// a cycle name is shown.
        public var cycleName: String?
        public var planCompletion: Double?
        public var extraExercises: Int
        public var extraSets: Int
        /// Same rule as `Summary.fullRepsSets`/`repsComparedSets`: AMRAP rows are excluded
        /// (issue #408).
        public var fullRepsSets: Int
        public var repsComparedSets: Int
        /// RPE points, same rule as `Summary.rpeDeviation`.
        public var rpeDeviation: Double?
    }

    /// The two groups the weekly RPE line splits into (issue #949): main lifts with their
    /// variations, and accessories. Warm-ups, mobility, stretches and rehab belong to neither.
    nonisolated public enum RPEGroup: Equatable, Sendable {
        case main
        case accessory

        init?(_ kind: ExerciseKind) {
            switch kind {
            case .mainLift, .variation: self = .main
            case .accessory: self = .accessory
            case .warmUp, .mobility, .stretch, .rehab: return nil
            }
        }
    }

    /// One week's RPE deviation per group (issue #949), same rule as `Summary.rpeDeviation`.
    public struct WeekRPE: Equatable, Identifiable {
        /// The week's `TrainingCycle.id`.
        public var id: UUID
        /// Raw cycle name, possibly empty.
        public var name: String
        public var isDeload: Bool
        /// Mean of `actual − planned` RPE over the week's main-lift and variation sets; nil
        /// without such a set.
        public var main: Double?
        public var mainSets: Int
        /// The same over the week's accessory sets.
        public var accessory: Double?
        public var accessorySets: Int
    }

    /// One planned-vs-actual RPE comparison: the difference in RPE points, tagged with the
    /// slot's main lift (nil for anything else) for the per-lift breakdown and with the group of
    /// the exercise done for the weekly line.
    private struct RPEPair {
        var deviation: Double
        var mainLiftID: UUID?
        var group: RPEGroup?
        /// The effective exercise of the slot (issue #980), for the per-exercise breakdown.
        var exerciseID: UUID?
    }

    /// One exercise's RPE deviation over the block (issue #980): main lifts, variations and
    /// accessories alike, each in its `RPEGroup`.
    public struct ExerciseRPE: Equatable, Identifiable, Sendable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        public var group: RPEGroup
        /// Signed mean of `actual − planned` RPE in points over `ratedSets`.
        public var rpeDeviation: Double
        /// How many set pairs the mean is taken over.
        public var ratedSets: Int

        public init(id: UUID, name: String, group: RPEGroup, rpeDeviation: Double, ratedSets: Int) {
            self.id = id
            self.name = name
            self.group = group
            self.rpeDeviation = rpeDeviation
            self.ratedSets = ratedSets
        }
    }

    /// Raw counts/pairs before the final ratio/mean reduction — shared shape for a
    /// single day and for the whole-block fold.
    private struct Basis {
        var plannedSetTotal = 0
        var performedPlannedCount = 0
        var extraExercises = 0
        var extraSets = 0
        var fullRepsSets = 0
        var repsComparedSets = 0
        var rpePairs: [RPEPair] = []
        /// Display names of the main lifts seen in `rpePairs`, by effective exercise id.
        var mainLiftNames: [UUID: String] = [:]
        /// Display name and group of every exercise seen in `rpePairs` (issue #980).
        var exercises: [UUID: (name: String, group: RPEGroup)] = [:]

        static func += (lhs: inout Basis, rhs: Basis) {
            lhs.plannedSetTotal += rhs.plannedSetTotal
            lhs.performedPlannedCount += rhs.performedPlannedCount
            lhs.extraExercises += rhs.extraExercises
            lhs.extraSets += rhs.extraSets
            lhs.fullRepsSets += rhs.fullRepsSets
            lhs.repsComparedSets += rhs.repsComparedSets
            lhs.rpePairs += rhs.rpePairs
            lhs.mainLiftNames.merge(rhs.mainLiftNames) { current, _ in current }
            lhs.exercises.merge(rhs.exercises) { current, _ in current }
        }
    }

    /// Block-level summary plus the per-day breakdown. Block-level figures are computed from the
    /// FULL pair/count basis across every resolved day — not by averaging the day figures — so
    /// every set counts once, whichever day it was on.
    public static func summary(days: [TrainingDay]) -> Summary {
        let resolved = days
            // Cycling days (issue #446) have no sets to adhere to; they're not strength sessions.
            .filter { !$0.isCycling && $0.status != .planned }
            .sorted { sortKey($0) < sortKey($1) }

        var blockBasis = Basis()
        var breakdowns: [DayBreakdown] = []
        for day in resolved {
            let basis = dayBasis(day)
            breakdowns.append(DayBreakdown(
                dayID: day.id, date: day.date, status: day.status,
                cycleID: day.cycle?.id, cycleName: day.cycle?.name,
                planCompletion: completion(basis),
                extraExercises: basis.extraExercises,
                extraSets: basis.extraSets,
                fullRepsSets: basis.fullRepsSets,
                repsComparedSets: basis.repsComparedSets,
                rpeDeviation: mean(basis.rpePairs.map(\.deviation))
            ))
            blockBasis += basis
        }

        return Summary(
            planCompletion: completion(blockBasis),
            extraExercises: blockBasis.extraExercises,
            extraSets: blockBasis.extraSets,
            fullRepsSets: blockBasis.fullRepsSets,
            repsComparedSets: blockBasis.repsComparedSets,
            rpeDeviation: mean(blockBasis.rpePairs.map(\.deviation)),
            mainLifts: mainLiftDeviations(blockBasis),
            days: breakdowns
        )
    }

    /// The RPE deviation per week of the block (issue #949), one entry per cycle in `cycles`'
    /// order, split into main lifts with variations and accessories. Same pairs as `summary`:
    /// strength days that aren't planned any more, sets with both a planned and a logged RPE,
    /// grouped by the exercise done. A day without a cycle counts in `summary` but in no week.
    public static func weeklyRPE(days: [TrainingDay], cycles: [TrainingCycle]) -> [WeekRPE] {
        var pairsByCycle: [UUID: [RPEPair]] = [:]
        for day in days where !day.isCycling && day.status != .planned {
            guard let cycleID = day.cycle?.id else { continue }
            pairsByCycle[cycleID, default: []] += dayBasis(day).rpePairs
        }
        return cycles.map { cycle in
            let pairs = pairsByCycle[cycle.id] ?? []
            let main = pairs.filter { $0.group == .main }.map(\.deviation)
            let accessory = pairs.filter { $0.group == .accessory }.map(\.deviation)
            return WeekRPE(
                id: cycle.id, name: cycle.name, isDeload: cycle.isDeloadWeek,
                main: mean(main), mainSets: main.count,
                accessory: mean(accessory), accessorySets: accessory.count
            )
        }
    }

    /// The RPE deviation per exercise over `days` (issue #980): the same pairs as `summary` (strength
    /// days that aren't planned any more, sets with both a planned and a logged RPE), grouped by
    /// the exercise done. Warm-ups, mobility, stretches and rehab belong to no group and are left
    /// out. Largest deviation first, then by name.
    public static func rpeByExercise(days: [TrainingDay]) -> [ExerciseRPE] {
        var basis = Basis()
        for day in days where !day.isCycling && day.status != .planned {
            basis += dayBasis(day)
        }
        var byExercise: [UUID: [Double]] = [:]
        for pair in basis.rpePairs where pair.group != nil {
            guard let id = pair.exerciseID else { continue }
            byExercise[id, default: []].append(pair.deviation)
        }
        return byExercise.compactMap { id, deviations -> ExerciseRPE? in
            guard let info = basis.exercises[id], let deviation = mean(deviations) else { return nil }
            return ExerciseRPE(
                id: id, name: info.name, group: info.group, rpeDeviation: deviation, ratedSets: deviations.count
            )
        }
        .sorted { lhs, rhs in
            if lhs.rpeDeviation != rhs.rpeDeviation { return lhs.rpeDeviation > rhs.rpeDeviation }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Groups the RPE pairs by main lift — one `LiftDeviation` per lift with any pair, by name.
    private static func mainLiftDeviations(_ basis: Basis) -> [LiftDeviation] {
        var byLift: [UUID: [Double]] = [:]
        for pair in basis.rpePairs {
            guard let id = pair.mainLiftID else { continue }
            byLift[id, default: []].append(pair.deviation)
        }
        return byLift.compactMap { id, deviations -> LiftDeviation? in
            guard let deviation = mean(deviations) else { return nil }
            return LiftDeviation(
                id: id, name: basis.mainLiftNames[id] ?? "", rpeDeviation: deviation,
                ratedSets: deviations.count
            )
        }
        .sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    // MARK: - Ordering

    /// Cycle-major sort key (issue #296): bucket (0 = has a cycle, 1 = defensive nil-cycle
    /// trailing bucket), then cycle sortOrder, then date, then day sortOrder — an edited date can
    /// never interleave cycles, matching the PDF export's per-cycle grouping. A day with no cycle
    /// (should not occur; the root cycle is never deletable) sorts after every day that has one.
    private struct SortKey: Comparable {
        var bucket: Int
        var cycleSortOrder: Int
        var date: Date
        var daySortOrder: Int

        static func < (lhs: SortKey, rhs: SortKey) -> Bool {
            (lhs.bucket, lhs.cycleSortOrder, lhs.date, lhs.daySortOrder)
                < (rhs.bucket, rhs.cycleSortOrder, rhs.date, rhs.daySortOrder)
        }
    }

    private static func sortKey(_ day: TrainingDay) -> SortKey {
        guard let cycle = day.cycle else {
            return SortKey(bucket: 1, cycleSortOrder: 0, date: day.date, daySortOrder: day.sortOrder)
        }
        return SortKey(bucket: 0, cycleSortOrder: cycle.sortOrder, date: day.date, daySortOrder: day.sortOrder)
    }

    // MARK: - Per-day basis

    /// Folds one day's slots into a `Basis`. A `.skipped` day still adds its slots' `plannedSets`
    /// to the denominator (below) but is walked no further — no performed sets exist for it by
    /// convention, so it contributes nothing to actuals.
    private static func dayBasis(_ day: TrainingDay) -> Basis {
        var basis = Basis()
        let countsActuals = day.status != .skipped
        for slot in day.sortedExercises {
            basis.plannedSetTotal += slot.plannedSets
            guard countsActuals else { continue }
            fold(slot, into: &basis)
        }
        return basis
    }

    /// One slot's contribution: extra-exercise/extra-set counts, the full-reps count and the RPE
    /// pairs. A gym-added
    /// slot (`plannedSets == 0`) counts at most once toward `extraExercises` and is otherwise out
    /// of the basis entirely — it has no plan rows to pair against.
    private static func fold(_ slot: PlannedExercise, into basis: inout Basis) {
        let performed = slot.sortedLoggedSets.filter { !$0.isSkipped }
        guard slot.plannedSets > 0 else {
            if !performed.isEmpty { basis.extraExercises += 1 }
            return
        }

        for set in performed {
            if set.planIndex < slot.plannedSets {
                basis.performedPlannedCount += 1
            } else {
                basis.extraSets += 1
            }
        }

        let target = slot.effectiveExercise?.target ?? .reps
        let mainLift = slot.effectiveExercise.flatMap { $0.kind == .mainLift ? $0 : nil }
        let group = noteExercise(of: slot, into: &basis)
        for (index, plan) in slot.resolvedSetPlans.enumerated() {
            guard let actual = performed.first(where: { $0.planIndex == index }) else { continue }
            if plan.reps > 0, !plan.isAMRAP(for: target) {
                basis.repsComparedSets += 1
                if actual.reps >= plan.reps { basis.fullRepsSets += 1 }
            }
            if plan.rpe > 0, let actualRPE = actual.rpe, actualRPE > 0 {
                basis.rpePairs.append(RPEPair(
                    deviation: actualRPE - plan.rpe, mainLiftID: mainLift?.id, group: group,
                    exerciseID: slot.effectiveExercise?.id
                ))
            }
        }
    }

    /// Records the slot's main lift and its exercise's group (issue #980) by id; returns that group.
    private static func noteExercise(of slot: PlannedExercise, into basis: inout Basis) -> RPEGroup? {
        guard let effective = slot.effectiveExercise else { return nil }
        if effective.kind == .mainLift { basis.mainLiftNames[effective.id] = effective.name }
        guard let group = RPEGroup(effective.kind) else { return nil }
        basis.exercises[effective.id] = (name: effective.name, group: group)
        return group
    }

    // MARK: - Reductions

    private static func completion(_ basis: Basis) -> Double? {
        guard basis.plannedSetTotal > 0 else { return nil }
        return Double(basis.performedPlannedCount) / Double(basis.plannedSetTotal)
    }

    /// Plain mean, one vote per set; nil for an empty basis.
    private static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}
