import Foundation

/// What each trained strength session of an earlier block achieved, one short result per row of
/// the block's screen: the lead lift's top set, its estimated 1RM and the change against the last
/// time, and a mark only where the session left the plan or set a best. A session that went as
/// planned carries no mark, so the marks stand out.
///
/// Every figure is the session summary's (`StrengthSessionSummary`), so a row says what the
/// session's own overview says. The histories behind it are walked once per exercise of the
/// block, not once per day.
///
/// MainActor-isolated by the project default since it reads `@Model` objects.
public enum EarlierBlockSessions {

    /// RPE points above the plan, as the day's mean over its rated planned sets, from which a
    /// session is marked as harder than planned.
    public static let rpeMarkThreshold = 0.5

    /// One session's row.
    public struct Result: Equatable {
        /// The session's lead set: the first main lift performed with weight, else the first
        /// loaded exercise (the summary's headline lead). Nil for a session without a loaded set.
        public var topSet: StrengthSessionSummary.TopSet?
        /// The lead lift's estimated 1RM today, in kilograms; nil when the lead is no main lift
        /// or no set passed the reliability rule.
        public var estimatedOneRM: Double?
        /// That estimate minus the last earlier day's, in kilograms.
        public var oneRMChange: Double?
        /// In display order; empty when the session went as planned.
        public var marks: [Mark]
        /// Whether anything was performed at all.
        public var hasSets: Bool
    }

    public enum Mark: Equatable {
        /// A best of the lead lift or of a main lift.
        case record
        /// Fewer planned sets performed than planned.
        case setsMissing(done: Int, planned: Int)
        /// Not every compared set reached its planned reps.
        case setsShort(full: Int, compared: Int)
        /// The day's mean RPE deviation, at least `rpeMarkThreshold` above the plan.
        case rpeAbovePlan(Double)
    }

    /// The result of every completed strength day of `block`, by day id. Rides and days that
    /// aren't completed have none. `increment`/`oneRMIncrement` are the rounding steps, `curves`
    /// the athlete's `LoadCurves`, `snapshots` the block's athlete's 1RM history — as for the
    /// session summary.
    public static func results(
        for block: TrainingBlock,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        calendar: Calendar = .current
    ) -> [UUID: Result] {
        let sources = RecordSources(snapshots: snapshots, curves: curves, calendar: calendar)
        var histories: [UUID: [ExerciseHistory.Point]] = [:]
        let history: (Exercise) -> [ExerciseHistory.Point] = { exercise in
            if let known = histories[exercise.id] { return known }
            let points = ExerciseHistory.points(
                for: exercise, allMetrics: allMetrics, sources: sources,
                increment: increment, oneRMIncrement: oneRMIncrement
            )
            histories[exercise.id] = points
            return points
        }
        var results: [UUID: Result] = [:]
        for day in block.allDays where day.status == .completed && !day.isCycling {
            let summary = StrengthSessionSummary.summary(of: day, history: history)
            results[day.id] = result(of: day, summary: summary)
        }
        return results
    }

    /// One day's row from its summary.
    static func result(of day: TrainingDay, summary: StrengthSessionSummary.Summary) -> Result {
        let lead = summary.headline.lead
        let leadLift = summary.mainLifts.first { $0.id == lead?.exerciseID }
        var marks: [Mark] = []
        let markedIDs = Set(summary.mainLifts.map(\.id)).union(lead.map { [$0.exerciseID] } ?? [])
        if summary.records.contains(where: { markedIDs.contains($0.id) }) {
            marks.append(.record)
        }
        let sets = plannedSets(of: day)
        if sets.planned > 0, sets.done < sets.planned {
            marks.append(.setsMissing(done: sets.done, planned: sets.planned))
        }
        if summary.repsComparedSets > 0, summary.fullRepsSets < summary.repsComparedSets {
            marks.append(.setsShort(full: summary.fullRepsSets, compared: summary.repsComparedSets))
        }
        if let deviation = summary.rpeDeviation, deviation >= rpeMarkThreshold - 1e-9 {
            marks.append(.rpeAbovePlan(deviation))
        }
        let hasSets = day.sortedExercises.contains { !$0.performedSets.isEmpty }
        return Result(
            topSet: lead,
            estimatedOneRM: leadLift?.estimatedOneRM,
            oneRMChange: leadLift?.oneRMChange,
            marks: hasSets ? marks : [],
            hasSets: hasSets
        )
    }

    /// Planned sets of the day and how many of them were performed, on `PlanAdherence`'s rule: a
    /// performed set counts toward the plan when its index lies within the slot's planned sets.
    static func plannedSets(of day: TrainingDay) -> (done: Int, planned: Int) {
        var done = 0, planned = 0
        for slot in day.sortedExercises where slot.plannedSets > 0 {
            planned += slot.plannedSets
            done += slot.performedSets.filter { $0.planIndex < slot.plannedSets }.count
        }
        return (done, planned)
    }
}
