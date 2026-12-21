import Foundation

/// The review of a finished block (issue #521, review section 11): where the block ended instead
/// of where it started. Per main lift the running 1RM estimate at the start and at the end, how
/// well the plan was kept, hard sets per muscle and week, the block's bests, its rides, and what
/// the deload did.
///
/// A lift's start and end are its running estimate (`OneRepMaxEstimate`, issue #745) after the
/// block's first and after its last measured day of the lift, deload days included: a single
/// day's form varies by more than a block's change, so the days' own values would judge the block
/// by its first and last day's form. The other figures follow the rules of the Progress tab (#520)
/// and stage 0b: the bests and the deload's before and after from reliable sets
/// (`OneRepMax.isReliableEstimate`, #503) and outside deload weeks (`ProgressTrend.deloadDayIDs`),
/// the top set is the first working set (#504), plan vs. actual from `PlanAdherence` (#505), hard
/// sets per week from `TonnageDistribution` (#506).
///
/// "Before" and "after" the deload read the exercise's whole history (`ExerciseHistory.points`),
/// so a deload at the end of a block shows its effect once the next block has started.
///
/// MainActor-isolated by the project default since it reads `@Model` objects.
public enum BlockReview {

    /// Everything the review shows.
    public struct Review: Equatable {
        public var blockID: UUID
        public var name: String
        /// The first and the last day of the block that was trained (completed), if any.
        public var firstDate: Date?
        public var lastDate: Date?
        /// Cycles that hold at least one day — a cycle is a week in a block.
        public var weeks: Int
        public var completedDays: Int
        public var skippedDays: Int
        /// One entry per main lift performed in the block, in name order.
        public var lifts: [LiftChange]
        public var adherence: PlanAdherence.Summary
        /// Hard sets per muscle group and week, as the statistics count them.
        public var hardSets: TonnageDistribution.Result
        /// The block's systemic load per week and exercise (issue #977); nil without done load.
        public var systemicLoad: BlockSystemicLoad.Summary?
        /// The block's bests, one per exercise at most, in name order.
        public var records: [StrengthSessionSummary.Record]
        /// nil when the block holds no ridden day.
        public var ride: RideFigures?
        /// nil when the block has no trained deload week.
        public var deload: DeloadEffect?
        /// Whether the block is closed: its days still planned were never trained (issue #980).
        public var isClosed: Bool = false
        /// The block page's figures (issue #980).
        public var sessions: Sessions = .empty
        public var progress: StrengthProgress = .empty
        public var effort: Effort = .empty
    }

    /// One main lift's running 1RM estimate at the start and at the end of the block.
    public struct LiftChange: Equatable, Identifiable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        /// The running estimate after the block's first and after its last measured day of the
        /// lift (dated to that day); nil when no set of the block was rated. Equal when only one
        /// day was.
        public var start: ProgressTrend.Sample?
        public var end: ProgressTrend.Sample?
        /// Half the width of each estimate's spread (± kg, 80 %), next to `start` and `end`.
        public var startBand: Double?
        public var endBand: Double?

        public init(
            id: UUID, name: String, start: ProgressTrend.Sample?, end: ProgressTrend.Sample?,
            startBand: Double? = nil, endBand: Double? = nil
        ) {
            self.id = id
            self.name = name
            self.start = start
            self.end = end
            self.startBand = startBand
            self.endBand = endBand
        }

        /// End minus start in kilograms; nil unless both stem from different days.
        public var change: Double? {
            guard let start, let end, end.date > start.date else { return nil }
            return end.value - start.value
        }

        /// `change` as a share of the start (+0.04 = +4 %).
        public var relativeChange: Double? {
            guard let change, let start, start.value > 0 else { return nil }
            return change / start.value
        }
    }

    /// The block's rides.
    public struct RideFigures: Equatable {
        public var rides: Int
        public var durationSeconds: Double
        /// Σ of the rides' work; nil when no ride recorded any.
        public var kilojoules: Double?
        /// FTP the first and the last ride of the block started with, when known.
        public var firstThresholdWatts: Int?
        public var lastThresholdWatts: Int?
        /// The unit ridden most often in the block (ties: the one ridden last) and its efficiency
        /// (W per beat) as the ride history judges it (`RideTrend.efficiencyChange`, issue #748):
        /// from four rides on the mean of the first two against the last two (from 4 %), else the
        /// first against the last (from 6 %), better or worse only beyond the ride-to-ride noise;
        /// nil with fewer than two such rides.
        public var unitName: String?
        public var efficiency: RideTrend.Change?
    }

    /// What the deload did: each main lift's reading before and after the deload week.
    public struct DeloadEffect: Equatable {
        public var weekName: String
        /// The deload week's first and last day.
        public var start: Date
        public var end: Date
        /// Main lifts with a reading before the deload, in name order.
        public var lifts: [DeloadLift]
    }

    public struct DeloadLift: Equatable, Identifiable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        /// The last day before the deload.
        public var before: Reading
        /// The first day after it; nil until one was trained.
        public var after: Reading?

        /// Both top sets are the same weight × reps, so their first-set RPEs compare directly.
        public var isSameSet: Bool {
            guard let after, let weight = before.topWeight, let reps = before.topReps else { return false }
            return after.topWeight == weight && after.topReps == reps
        }

        /// After minus before, in kilograms; nil unless both carry an estimate.
        public var oneRMChange: Double? {
            guard let value = before.estimatedOneRM, let afterValue = after?.estimatedOneRM else { return nil }
            return afterValue - value
        }

        /// After minus before in RPE points at the same top set; nil otherwise.
        public var rpeChange: Double? {
            guard isSameSet, let value = before.firstWorkingSetRPE,
                  let afterValue = after?.firstWorkingSetRPE else { return nil }
            return afterValue - value
        }
    }

    /// One training day of a lift.
    public struct Reading: Equatable {
        public var date: Date
        public var estimatedOneRM: Double?
        public var topWeight: Double?
        public var topReps: Int?
        public var firstWorkingSetRPE: Double?
    }

    // MARK: - End of a block

    /// Whether `day` is where its block ended: the block is closed (its last day done, or closed
    /// by hand) and `day` is its latest completed day. The finished session's overview then
    /// offers the review. The hidden container of free rides is no block to review.
    public static func endsBlock(_ day: TrainingDay) -> Bool {
        guard day.status == .completed, let block = day.cycle?.block,
              !block.isArchived, !block.holdsFreeRides, BlockLifecycle.isClosed(block.lifecycleCandidate)
        else { return false }
        let last = block.allDays.filter { $0.status == .completed }.max { $0.date < $1.date }
        return last?.id == day.id
    }

    // MARK: - Review

    /// The review of `block`. `allMetrics`, `snapshots` and `blocks` (the profile's blocks, for
    /// the deload weeks of the lifts' whole history) as for the Progress tab; `curves` the
    /// athlete's `LoadCurves` (issue #734).
    public static func review(
        of block: TrainingBlock,
        blocks: [TrainingBlock],
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        profile: PowerProfile?,
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> Review {
        let days = block.allDays
        let blockDayIDs = Set(days.map(\.id))
        let completed = days.filter { $0.status == .completed }
        let deloadDays = ProgressTrend.deloadDayIDs(
            in: blocks.contains { $0.id == block.id } ? blocks : blocks + [block],
            exercises: allMetrics, snapshots: snapshots
        )

        let deloadCycles = deloadCycleIDs(of: block, allMetrics: allMetrics, snapshots: snapshots)
        let figures = exerciseFigures(of: block, FigureInputs(
            blockDayIDs: blockDayIDs, allMetrics: allMetrics,
            sources: RecordSources(snapshots: snapshots, curves: curves, calendar: calendar),
            increment: increment, oneRMIncrement: oneRMIncrement, curves: curves, calendar: calendar,
            deloadDays: deloadDays
        ))
        let lifts = figures.lifts
        let changes = figures.changes
        let records = figures.records
        let histories = figures.histories

        return Review(
            blockID: block.id,
            name: block.name,
            firstDate: completed.map(\.date).min(),
            lastDate: completed.map(\.date).max(),
            weeks: block.sortedCycles.filter { !$0.sortedDays.isEmpty }.count,
            completedDays: completed.count,
            skippedDays: days.filter { $0.status == .skipped }.count,
            lifts: lifts.sorted { inNameOrder($0.name, $1.name) },
            adherence: PlanAdherence.summary(days: days),
            hardSets: TonnageDistribution.distribution(
                days: days, allMetrics: allMetrics, snapshots: snapshots,
                increment: increment, values: .actual, measure: .hardSets
            ),
            systemicLoad: BlockSystemicLoad.summary(
                of: block, blocks: blocks, allMetrics: allMetrics, snapshots: snapshots
            ),
            records: records.sorted { inNameOrder($0.name, $1.name) },
            ride: rideFigures(days: days, profile: profile),
            deload: deloadEffect(
                in: block, histories: histories.values.sorted { inNameOrder($0.0.name, $1.0.name) },
                deloadDays: deloadDays, allMetrics: allMetrics, snapshots: snapshots
            ),
            isClosed: BlockLifecycle.isClosed(block.lifecycleCandidate),
            sessions: sessions(of: block, deloadCycles: deloadCycles, today: today, calendar: calendar),
            progress: progress(changes),
            effort: effort(days: days, cycles: block.sortedCycles, deloadCycles: deloadCycles)
        )
    }

    /// The block's deload weeks by `TrainingCycle.id`, one rule for the whole page
    /// (`InterchangeWeeklySeries.markDeloads`: flag, name or a light week; issue #980).
    private static func deloadCycleIDs(
        of block: TrainingBlock, allMetrics: [Exercise], snapshots: [StrengthSnapshot]
    ) -> Set<UUID> {
        let weeks = InterchangeWeeklySeries.markDeloads(
            InterchangeWeeklySeries.cycleWeeks(of: block),
            inputs: InterchangeWeeklySeries.Inputs(exercises: allMetrics, snapshots: snapshots)
        )
        return Set(weeks.filter(\.isDeload).map(\.cycle.id))
    }

    /// What `exerciseFigures` works from.
    private struct FigureInputs {
        var blockDayIDs: Set<UUID>
        var allMetrics: [Exercise]
        var sources: RecordSources
        var increment: Double
        var oneRMIncrement: Double
        var curves: LoadCurves
        var calendar: Calendar
        var deloadDays: Set<UUID>
    }

    /// What `review` reads per performed exercise.
    private struct ExerciseFigures {
        var lifts: [LiftChange] = []
        var changes: [ExerciseChange] = []
        var records: [StrengthSessionSummary.Record] = []
        var histories: [UUID: (Exercise, [ExerciseHistory.Point])] = [:]
    }

    /// Per exercise performed in the block: its best, its change over the block (issue #980) and,
    /// for a main lift, its running 1RM estimate with its history for the deload's effect.
    private static func exerciseFigures(of block: TrainingBlock, _ inputs: FigureInputs) -> ExerciseFigures {
        let blockDayIDs = inputs.blockDayIDs
        let curves = inputs.curves
        let calendar = inputs.calendar
        let deloadDays = inputs.deloadDays
        var figures = ExerciseFigures()
        for exercise in performedExercises(in: block) {
            let history = ExerciseHistory.points(
                for: exercise, allMetrics: inputs.allMetrics, sources: inputs.sources,
                increment: inputs.increment, oneRMIncrement: inputs.oneRMIncrement
            )
            let inBlock = history.filter { !blockDayIDs.isDisjoint(with: $0.dayIDs) }
            guard !inBlock.isEmpty else { continue }
            if let record = record(for: exercise, history: history, inBlock: inBlock) {
                figures.records.append(record)
            }
            let estimate = exercise.kind == .mainLift || exercise.kind == .variation
                ? liftChange(of: exercise, inBlock: inBlock, curves: curves, calendar: calendar)
                : nil
            if let change = exerciseChange(of: exercise, lift: estimate, inBlock: inBlock, deloadDays: deloadDays) {
                figures.changes.append(change)
            }
            guard exercise.kind == .mainLift, let estimate else { continue }
            figures.histories[exercise.id] = (exercise, history)
            figures.lifts.append(estimate)
        }
        return figures
    }

    /// A main lift's change over the block (issue #745): its running estimate after the first and
    /// after the last calendar day of `inBlock` (the lift's days of the block) that measured it.
    static func liftChange(
        of exercise: Exercise, inBlock: [ExerciseHistory.Point], curves: LoadCurves, calendar: Calendar
    ) -> LiftChange {
        let blockDays = Set(inBlock.map { calendar.startOfDay(for: $0.date) })
        let states = OneRepMaxEstimate.states(for: exercise, curves: curves, calendar: calendar)
            .filter { blockDays.contains($0.date) }
        let first = states.first
        let last = states.last
        return LiftChange(
            id: exercise.id, name: exercise.name,
            start: first.map { ProgressTrend.Sample(date: $0.date, value: $0.kilograms) },
            end: last.map { ProgressTrend.Sample(date: $0.date, value: $0.kilograms) },
            startBand: first?.band, endBand: last?.band
        )
    }

    nonisolated private static func inNameOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }

    /// The block's effective exercises with at least one performed set, each once, in day order.
    static func performedExercises(in block: TrainingBlock) -> [Exercise] {
        var seen = Set<UUID>()
        var result: [Exercise] = []
        for day in block.allDays.sorted(by: { $0.date < $1.date }) where day.status == .completed {
            for (exercise, _) in StrengthSessionSummary.performedExercises(of: day)
            where seen.insert(exercise.id).inserted {
                result.append(exercise)
            }
        }
        return result
    }

    // MARK: - Records

    /// The block's best of one exercise: a main lift that cleared its tracked 1RM in the block
    /// (with the block's highest estimate), else the heaviest top set of the block when it beats
    /// every day before the block. A first-ever block sets no weight record.
    static func record(
        for exercise: Exercise, history: [ExerciseHistory.Point], inBlock: [ExerciseHistory.Point]
    ) -> StrengthSessionSummary.Record? {
        if exercise.kind == .mainLift, inBlock.contains(where: \.isRecord) {
            let best = inBlock.compactMap(\.estimatedOneRM).max()
            return .init(id: exercise.id, name: exercise.name, kind: .estimatedOneRM(best))
        }
        guard let firstDate = inBlock.first?.date,
              let earlierBest = history.filter({ $0.date < firstDate }).compactMap(\.topWeight).max(),
              let best = inBlock.filter({ $0.topWeight != nil }).max(by: { ($0.topWeight ?? 0) < ($1.topWeight ?? 0) }),
              let weight = best.topWeight, let reps = best.topReps,
              weight > earlierBest
        else { return nil }
        return .init(id: exercise.id, name: exercise.name, kind: .heaviestWeight(weight, reps: reps))
    }

    // MARK: - Rides

    static func rideFigures(days: [TrainingDay], profile: PowerProfile?) -> RideFigures? {
        let rides = days
            .filter { $0.status == .completed && $0.rideResult != nil }
            .sorted { RideHistory.riddenAt($0) < RideHistory.riddenAt($1) }
        let points = RideTrend.points(rides, profile: profile)
        guard !points.isEmpty else { return nil }
        let work = points.compactMap(\.summary.kilojoules)
        let thresholds = points.compactMap(\.thresholdWatts)

        let byUnit = Dictionary(grouping: rides) { RideHistory.key(of: $0) ?? "" }.filter { !$0.key.isEmpty }
        let unit = byUnit.values.max { lhs, rhs in
            let lhsLast = lhs.last.map { RideHistory.riddenAt($0) } ?? .distantPast
            let rhsLast = rhs.last.map { RideHistory.riddenAt($0) } ?? .distantPast
            return (lhs.count, lhsLast) < (rhs.count, rhsLast)
        }
        let efficiency = unit.flatMap { RideTrend.efficiencyChange(RideTrend.points($0, profile: profile)) }

        return RideFigures(
            rides: points.count,
            durationSeconds: points.reduce(0) { $0 + $1.summary.durationSeconds },
            kilojoules: work.isEmpty ? nil : work.reduce(0, +),
            firstThresholdWatts: thresholds.first,
            lastThresholdWatts: thresholds.last,
            unitName: efficiency == nil ? nil : unit?.last?.rideName,
            efficiency: efficiency
        )
    }

    // MARK: - Deload

    /// The block's last deload week with a trained day, and each main lift's last day before it
    /// and first day after it (outside deload weeks, across blocks).
    static func deloadEffect(
        in block: TrainingBlock, histories: [(Exercise, [ExerciseHistory.Point])],
        deloadDays: Set<UUID>, allMetrics: [Exercise], snapshots: [StrengthSnapshot]
    ) -> DeloadEffect? {
        let inputs = InterchangeWeeklySeries.Inputs(exercises: allMetrics, snapshots: snapshots)
        let weeks = InterchangeWeeklySeries.markDeloads(InterchangeWeeklySeries.cycleWeeks(of: block), inputs: inputs)
        guard let week = weeks.last(where: { $0.isDeload && $0.days.contains { $0.status == .completed } }),
              let start = week.days.map(\.date).min(), let end = week.days.map(\.date).max()
        else { return nil }
        let weekDayIDs = Set(week.days.map(\.id))

        let lifts = histories.compactMap { exercise, history -> DeloadLift? in
            let outside = history.filter { point in
                !point.dayIDs.allSatisfy(deloadDays.contains) && weekDayIDs.isDisjoint(with: point.dayIDs)
            }
            guard let before = outside.last(where: { $0.date < start }) else { return nil }
            let after = outside.first { $0.date > end }
            return DeloadLift(
                id: exercise.id, name: exercise.name,
                before: reading(before), after: after.map { reading($0) }
            )
        }
        guard !lifts.isEmpty else { return nil }
        return DeloadEffect(weekName: week.cycle.name, start: start, end: end, lifts: lifts)
    }

    private static func reading(_ point: ExerciseHistory.Point) -> Reading {
        Reading(
            date: point.date, estimatedOneRM: point.estimatedOneRM, topWeight: point.topWeight,
            topReps: point.topReps, firstWorkingSetRPE: point.firstWorkingSetRPE
        )
    }
}
