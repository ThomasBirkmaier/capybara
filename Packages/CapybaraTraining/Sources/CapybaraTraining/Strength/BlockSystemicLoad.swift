import Foundation

/// A block's systemic load per week and per exercise (issue #977): what tired the athlete in a
/// block, for the block review's "Systemic load" card and its detail page.
///
/// A hard set's load is `SystemicLoad.setLoad` of the exercise's resolved systemic load
/// (`Strain.effectiveFactor`, the value the Claude export carries) and the set's RPE. Sets are
/// counted exactly like the hard sets per muscle (`TonnageDistribution`) and the MCP server's
/// `weekly_series`, so the app and Claude show the same weekly sums:
///
/// - a week is a cycle with a strength day; ride days add nothing;
/// - done sets count only on completed days; a done set without a logged RPE counts with its
///   planned row's RPE, an extra set beyond the plan with the slot's last planned row; skipped
///   sets count nothing;
/// - planned sets are the resolved plan rows of every strength day of the week;
/// - a swapped slot counts plan and sets for the exercise performed (`effectiveExercise`).
///
/// The load per training week is the mean of the done load over the trained weeks (a completed
/// strength day, as `TonnageDistribution.weekCount(.actual)`) that aren't deload weeks
/// (`InterchangeWeeklySeries.markDeloads`); a block trained only in deload weeks takes those. The
/// per-exercise figures run over the same weeks.
///
/// Reads the SwiftData graph, so main-actor like `TonnageDistribution`; the maths itself is pure.
public enum BlockSystemicLoad {

    /// One exercise's part of the block's done load, per training week.
    public struct ExerciseLoad: Equatable, Identifiable {
        public var id: UUID
        public var name: String
        /// Done systemic load per training week.
        public var load: Double
        /// Done hard sets per training week.
        public var hardSets: Double
        /// Part of the block's done load (0…1).
        public var share: Double
    }

    /// One week (a cycle with a strength day) of the block.
    public struct Week: Equatable, Identifiable {
        /// The cycle's id.
        public var id: UUID
        public var name: String
        public var start: Date
        public var isDeload: Bool
        /// Whether the week holds a completed strength day.
        public var isTrained: Bool
        public var done: Double
        public var planned: Double
        /// Done load per exercise id.
        public var doneByExercise: [UUID: Double]
    }

    /// The leading exercises by load and the rest summed up.
    public struct Breakdown: Equatable {
        public var leading: [ExerciseLoad]
        /// Load per training week of the exercises not named.
        public var restLoad: Double
        public var restHardSets: Double
        public var restShare: Double
        /// How many exercises the rest holds.
        public var restCount: Int
    }

    public struct Summary: Equatable {
        /// Every week of the block in block order.
        public var weeks: [Week]
        /// Done load per training week.
        public var perWeek: Double
        /// Every exercise with done load, the most load first.
        public var exercises: [ExerciseLoad]
        /// The previous block's load per training week, when it can be compared (see
        /// `previousBlock`).
        public var previousPerWeek: Double?

        /// The change against the previous block (0.14 = 14 % more); nil without one.
        public var change: Double? {
            guard let previousPerWeek, previousPerWeek > 0 else { return nil }
            return perWeek / previousPerWeek - 1
        }

        /// The `count` exercises with the most load and the rest.
        public func breakdown(leading count: Int = 3) -> Breakdown {
            let named = Array(exercises.prefix(count))
            let rest = exercises.dropFirst(count)
            return Breakdown(
                leading: named,
                restLoad: rest.reduce(0) { $0 + $1.load },
                restHardSets: rest.reduce(0) { $0 + $1.hardSets },
                restShare: rest.reduce(0) { $0 + $1.share },
                restCount: rest.count
            )
        }

        /// The done load of `week` split into the given exercises (in their order) and the rest.
        public func segments(of week: Week, for exerciseIDs: [UUID]) -> (named: [Double], rest: Double) {
            let named = exerciseIDs.map { week.doneByExercise[$0] ?? 0 }
            return (named, max(0, week.done - named.reduce(0, +)))
        }
    }

    /// The muscle groups with the most and the fewest hard sets per week.
    public struct MuscleSpread: Equatable {
        public var most: MuscleGroup
        public var mostHardSets: Double
        public var fewest: MuscleGroup
        public var fewestHardSets: Double
    }

    /// A previous block counts for the comparison only when at least this share of its done
    /// sets carries an RPE (logged or planned): imported history often has none, and its load
    /// would read as almost nothing.
    public static let minimumRPECoverage = 0.5

    // MARK: - Summary

    /// The systemic load of `block`; nil until a hard set of a lifting exercise is done. `blocks` are
    /// the athlete's blocks, for the previous one; `allMetrics` resolve a variation's load.
    public static func summary(
        of block: TrainingBlock,
        blocks: [TrainingBlock],
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot]
    ) -> Summary? {
        guard var summary = ownSummary(of: block, allMetrics: allMetrics, snapshots: snapshots) else {
            return nil
        }
        if let previous = previousBlock(before: block, in: blocks, allMetrics: allMetrics),
           let previousSummary = ownSummary(of: previous, allMetrics: allMetrics, snapshots: snapshots),
           previousSummary.perWeek > 0 {
            summary.previousPerWeek = previousSummary.perWeek
        }
        return summary
    }

    /// The summary without the comparison.
    static func ownSummary(
        of block: TrainingBlock, allMetrics: [Exercise], snapshots: [StrengthSnapshot]
    ) -> Summary? {
        let inputs = InterchangeWeeklySeries.Inputs(exercises: allMetrics, snapshots: snapshots)
        let cycleWeeks = InterchangeWeeklySeries.markDeloads(
            InterchangeWeeklySeries.cycleWeeks(of: block), inputs: inputs
        )
        let tallies = cycleWeeks.compactMap { tally($0, allMetrics: allMetrics) }
        let weeks = tallies.map(\.week)
        guard weeks.contains(where: { $0.done > 0 }) else { return nil }
        let hardSetsByWeek = Dictionary(tallies.map { ($0.week.id, $0.hardSets) }) { first, _ in first }
        let names = tallies.reduce(into: [UUID: String]()) { result, tally in
            result.merge(tally.names) { first, _ in first }
        }

        let counted = trainingWeeks(weeks)
        let weekCount = Double(max(1, counted.count))
        var loadByExercise: [UUID: Double] = [:]
        var hardSetsByExercise: [UUID: Double] = [:]
        for week in counted {
            for (id, load) in week.doneByExercise { loadByExercise[id, default: 0] += load }
            for (id, sets) in hardSetsByWeek[week.id] ?? [:] { hardSetsByExercise[id, default: 0] += sets }
        }
        let total = loadByExercise.values.reduce(0, +)
        let exercises = loadByExercise
            .filter { $0.value > 0 }
            .map { id, load in
                ExerciseLoad(
                    id: id, name: names[id] ?? "—",
                    load: load / weekCount,
                    hardSets: (hardSetsByExercise[id] ?? 0) / weekCount,
                    share: total > 0 ? load / total : 0
                )
            }
            .sorted { ($1.load, $0.name) < ($0.load, $1.name) }
        return Summary(
            weeks: weeks,
            perWeek: counted.reduce(0) { $0 + $1.done } / weekCount,
            exercises: exercises,
            previousPerWeek: nil
        )
    }

    /// One week's load, its done hard sets and the names of its exercises, by exercise id.
    private struct WeekTally {
        var week: Week
        var hardSets: [UUID: Double] = [:]
        var names: [UUID: String] = [:]
    }

    /// The tally of one cycle; nil for a week without a strength day.
    private static func tally(
        _ cycleWeek: InterchangeWeeklySeries.Week, allMetrics: [Exercise]
    ) -> WeekTally? {
        let strengthDays = cycleWeek.days.filter { !$0.isCycling }
        guard !strengthDays.isEmpty else { return nil }
        var result = WeekTally(week: Week(
            id: cycleWeek.cycle.id, name: cycleWeek.cycle.name, start: cycleWeek.start,
            isDeload: cycleWeek.isDeload,
            isTrained: strengthDays.contains { $0.status == .completed },
            done: 0, planned: 0, doneByExercise: [:]
        ))
        for day in strengthDays {
            for slot in day.sortedExercises {
                guard let metric = slot.effectiveExercise else { continue }
                let factor = Strain.effectiveFactor(for: metric, allMetrics: allMetrics) ?? 0
                result.week.planned += plannedLoad(slot, factor: factor)
                guard day.status == .completed else { continue }
                let done = doneLoad(slot, factor: factor)
                result.week.done += done.load
                if done.load > 0 { result.week.doneByExercise[metric.id, default: 0] += done.load }
                if done.hardSets > 0 { result.hardSets[metric.id, default: 0] += done.hardSets }
                result.names[metric.id] = metric.name
            }
        }
        return result
    }

    /// The weeks the per-week figures run over: the trained weeks without a deload, or every
    /// trained week when all of them are deloads.
    static func trainingWeeks(_ weeks: [Week]) -> [Week] {
        let trained = weeks.filter(\.isTrained)
        let regular = trained.filter { !$0.isDeload }
        return regular.isEmpty ? trained : regular
    }

    // MARK: - Sets

    /// The RPE a done set counts with: its logged one, else its planned row's, an extra set the
    /// slot's last row's (issue #919); nil for a gym-added slot without a plan.
    static func countedRPE(of set: LoggedSet, plans: [SetPlan]) -> Double? {
        if let rpe = set.rpe, rpe > 0 { return rpe }
        guard let last = plans.last else { return nil }
        let plan = plans.indices.contains(set.setIndex) ? plans[set.setIndex] : last
        return plan.rpe > 0 ? plan.rpe : nil
    }

    /// The planned load of a slot: every plan row at its target RPE.
    static func plannedLoad(_ slot: PlannedExercise, factor: Double) -> Double {
        slot.resolvedSetPlans.reduce(0) { $0 + SystemicLoad.setLoad(systemicLoad: factor, rpe: $1.rpe) }
    }

    /// The done load and hard sets of a slot (its performed sets; the caller checks the day).
    static func doneLoad(_ slot: PlannedExercise, factor: Double) -> (load: Double, hardSets: Double) {
        let plans = slot.resolvedSetPlans
        var load = 0.0
        var hardSets = 0.0
        for set in slot.performedSets {
            guard let rpe = countedRPE(of: set, plans: plans),
                  rpe >= TonnageDistribution.hardSetMinimumRPE else { continue }
            hardSets += 1
            load += SystemicLoad.setLoad(systemicLoad: factor, rpe: rpe)
        }
        return (load, hardSets)
    }

    // MARK: - Previous block

    /// The block the athlete began last before `block` (by the first completed strength day,
    /// then id) among `blocks` of the same profile, when at least `minimumRPECoverage` of its done
    /// lifting sets carry an RPE; nil otherwise.
    static func previousBlock(
        before block: TrainingBlock, in blocks: [TrainingBlock], allMetrics: [Exercise]
    ) -> TrainingBlock? {
        guard let start = firstTrainedDate(of: block) else { return nil }
        let profileID = block.profile?.id
        let candidate = blocks
            .filter { $0.id != block.id && $0.profile?.id == profileID }
            .compactMap { other in firstTrainedDate(of: other).map { (other, $0) } }
            .filter { $0.1 < start }
            .max { ($0.1, $0.0.id.uuidString) < ($1.1, $1.0.id.uuidString) }?
            .0
        guard let candidate, rpeCoverage(of: candidate, allMetrics: allMetrics) >= minimumRPECoverage else {
            return nil
        }
        return candidate
    }

    /// The date of the block's first completed strength day.
    static func firstTrainedDate(of block: TrainingBlock) -> Date? {
        block.allDays
            .filter { !$0.isCycling && $0.status == .completed }
            .map(\.date)
            .min()
    }

    /// The share of the block's done lifting sets (on completed strength days) that carry an RPE,
    /// logged or planned; 0 without any.
    static func rpeCoverage(of block: TrainingBlock, allMetrics: [Exercise]) -> Double {
        var sets = 0
        var withRPE = 0
        for day in block.allDays where !day.isCycling && day.status == .completed {
            for slot in day.sortedExercises {
                guard let metric = slot.effectiveExercise, Strain.bearsStrain(metric.kind) else { continue }
                let plans = slot.resolvedSetPlans
                for set in slot.performedSets {
                    sets += 1
                    if countedRPE(of: set, plans: plans) != nil { withRPE += 1 }
                }
            }
        }
        return sets > 0 ? Double(withRPE) / Double(sets) : 0
    }

    // MARK: - Muscles

    /// The muscle groups with the most and the fewest hard sets in `hardSets` (a hard-set
    /// distribution, `TonnageDistribution.Measure.hardSets`); the sets of no group are left out.
    /// nil without a group.
    public static func muscleSpread(_ hardSets: TonnageDistribution.Result) -> MuscleSpread? {
        let named = hardSets.groups.compactMap { slice in slice.group.map { ($0, slice.tonnage) } }
        guard let most = named.max(by: { order($0, $1) }),
              let fewest = named.min(by: { order($0, $1) }) else { return nil }
        return MuscleSpread(most: most.0, mostHardSets: most.1, fewest: fewest.0, fewestHardSets: fewest.1)
    }

    /// Orders by hard sets, then by name so a tie always resolves the same way.
    private static func order(_ lhs: (MuscleGroup, Double), _ rhs: (MuscleGroup, Double)) -> Bool {
        (lhs.1, rhs.0.rawValue) < (rhs.1, lhs.0.rawValue)
    }
}
