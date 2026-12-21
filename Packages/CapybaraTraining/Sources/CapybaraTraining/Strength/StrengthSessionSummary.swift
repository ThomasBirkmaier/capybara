import Foundation

/// The summary of a finished strength session (issue #513), the strength counterpart of the
/// ride overview: one sentence, four tiles (duration, plan completion, hard sets, records) and a
/// line per main lift (its estimated 1RM against the last time, the RPE of its first working set
/// and of its last set).
///
/// Every figure follows the statistics rules of stage 0b: the estimated 1RM only from sets at
/// RPE ≥ 7 with at most 8 reps (`OneRepMax.isReliableEstimate`, #503), the top set is the first
/// set at the heaviest weight (`LiftProgression.firstWorkingSet`, #504), plan vs. actual counts
/// sets with full reps and RPE in points (`PlanAdherence`, #505), and a hard set is one at
/// RPE ≥ 7 (`TonnageDistribution.actualHardSets`, #506).
///
/// "Last time" is the exercise's previous calendar day in its whole history, across blocks
/// (`ExerciseHistory.points`), so a session pooled with another one on the same calendar day
/// shares that day's figures — the same pooling the exercise statistics use.
///
/// MainActor-isolated by the project default since it reads `@Model` objects.
public enum StrengthSessionSummary {

    /// Everything the summary shows.
    public struct Summary: Equatable {
        public var headline: Headline
        /// The stopwatch duration stamped at finish; nil for a session logged without it.
        public var durationSeconds: Double?
        /// Performed planned sets ÷ planned sets of the day; nil when nothing was planned.
        public var planCompletion: Double?
        /// Planned sets that reached their planned reps, out of `repsComparedSets`.
        public var fullRepsSets: Int
        public var repsComparedSets: Int
        /// Mean of `actual − planned` RPE in points over the day's rated planned sets.
        public var rpeDeviation: Double?
        /// Performed sets at RPE ≥ 7 (logged, else planned).
        public var hardSets: Int
        /// New bests of this session, in the day's exercise order.
        public var records: [Record]
        /// One entry per main lift performed today, in the day's exercise order.
        public var mainLifts: [MainLift]
    }

    /// The one sentence at the top: the lead lift's top set, its estimated-1RM change and how
    /// the day went against the plan. Each part is nil when there is nothing to say about it.
    public struct Headline: Equatable {
        /// The first main lift performed with weight, else the first loaded exercise performed.
        public var lead: TopSet?
        /// The lead lift's estimated 1RM today minus the last time it had one.
        public var oneRMChange: Double?
        public var plan: PlanVerdict?
    }

    /// How the day went against the plan's reps.
    public enum PlanVerdict: Equatable {
        /// Every compared set reached its planned reps.
        case allSetsFull
        /// `full` of `compared` sets reached their planned reps.
        case setsFull(full: Int, compared: Int)
    }

    /// "3 × 5 @ 140 kg": the day's top set of one exercise and how many sets were done at its
    /// weight.
    public struct TopSet: Equatable {
        public var exerciseID: UUID
        public var name: String
        /// Performed sets at the top set's weight with at least its reps (the top set included).
        public var sets: Int
        public var reps: Int
        /// Kilograms.
        public var weight: Double
    }

    /// A best of this session.
    public struct Record: Equatable, Identifiable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        public var kind: RecordKind
    }

    public enum RecordKind: Equatable {
        /// A main lift's set cleared the tracked 1RM (the ★ of the statistics); carries the
        /// session's estimated 1RM when one passes the reliability rule.
        case estimatedOneRM(Double?)
        /// The heaviest top set ever logged for this exercise (kilograms), beating every earlier
        /// day. A first-ever session sets no record.
        case heaviestWeight(Double, reps: Int)
    }

    /// One main lift's line.
    public struct MainLift: Equatable, Identifiable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        public var topSet: TopSet?
        /// Today's estimated 1RM (reliable sets only); nil when no set qualifies.
        public var estimatedOneRM: Double?
        /// The estimated 1RM of the last earlier day that had one, and that day.
        public var previousEstimatedOneRM: Double?
        public var previousDate: Date?
        public var firstWorkingSetRPE: Double?
        public var lastSetRPE: Double?
        /// Mean RPE deviation against the plan in points, nil without rated planned sets.
        public var rpeDeviation: Double?

        /// Today minus last time; nil unless both exist.
        public var oneRMChange: Double? {
            guard let estimatedOneRM, let previousEstimatedOneRM else { return nil }
            return estimatedOneRM - previousEstimatedOneRM
        }
    }

    /// The summary of `day`. `increment`/`oneRMIncrement` are the effective and 1RM rounding
    /// steps (`WeightUnitPreference`), as for the statistics; `calendar` pools days; `curves` the
    /// athlete's `LoadCurves` (issue #734).
    public static func summary(
        of day: TrainingDay,
        allMetrics: [Exercise],
        snapshots: [StrengthSnapshot],
        increment: Double = WeightSuggestion.plateIncrement,
        oneRMIncrement: Double = WeightSuggestion.plateIncrement,
        curves: LoadCurves = .standard,
        calendar: Calendar = .current
    ) -> Summary {
        let sources = RecordSources(snapshots: snapshots, curves: curves, calendar: calendar)
        return summary(of: day) { exercise in
            ExerciseHistory.points(
                for: exercise, allMetrics: allMetrics, sources: sources,
                increment: increment, oneRMIncrement: oneRMIncrement
            )
        }
    }

    /// The summary of `day` with each exercise's history handed in, so a caller summing up many
    /// days (`EarlierBlockSessions`) walks every exercise's history once, not once per day.
    static func summary(
        of day: TrainingDay, history: (Exercise) -> [ExerciseHistory.Point]
    ) -> Summary {
        let adherence = PlanAdherence.summary(days: [day])
        let dayFigures = adherence.days.first
        let rpeByLift = Dictionary(
            adherence.mainLifts.map { ($0.id, $0.rpeDeviation) }, uniquingKeysWith: { first, _ in first }
        )

        let parts = exerciseParts(of: day, rpeByLift: rpeByLift, history: history)
        let leadLift = parts.mainLifts.first { $0.topSet != nil }
        let lead = leadLift?.topSet ?? parts.loadedTopSets.first
        let headline = Headline(
            lead: lead,
            oneRMChange: leadLift?.oneRMChange,
            plan: verdict(full: dayFigures?.fullRepsSets ?? 0, compared: dayFigures?.repsComparedSets ?? 0)
        )
        let hardSets = day.sortedExercises.reduce(0) { $0 + TonnageDistribution.actualHardSets($1) }
        return Summary(
            headline: headline,
            durationSeconds: day.durationSeconds,
            planCompletion: dayFigures?.planCompletion,
            fullRepsSets: dayFigures?.fullRepsSets ?? 0,
            repsComparedSets: dayFigures?.repsComparedSets ?? 0,
            rpeDeviation: dayFigures?.rpeDeviation,
            hardSets: Int(hardSets),
            records: parts.records,
            mainLifts: parts.mainLifts
        )
    }

    // MARK: - Parts

    /// The per-exercise figures, in the day's exercise order.
    private struct ExerciseParts {
        var records: [Record] = []
        var mainLifts: [MainLift] = []
        /// Top sets of the loaded exercises, the headline's fallback lead.
        var loadedTopSets: [TopSet] = []
    }

    private static func exerciseParts(
        of day: TrainingDay, rpeByLift: [UUID: Double], history historyOf: (Exercise) -> [ExerciseHistory.Point]
    ) -> ExerciseParts {
        var parts = ExerciseParts()
        for (exercise, slots) in performedExercises(of: day) {
            let axis = LiftProgression.LiftAxis(load: exercise.load, target: exercise.target)
            let performed = slots.flatMap(\.performedSets)
            let topSet = topSet(of: performed, exercise: exercise, axis: axis)
            let history = historyOf(exercise)
            let index = history.firstIndex { $0.dayIDs.contains(day.id) }
            let current = index.map { history[$0] }
            let earlier = index.map { Array(history[..<$0]) } ?? []

            if let record = record(for: exercise, current: current, earlier: earlier) {
                parts.records.append(record)
            }
            if exercise.kind == .mainLift {
                let previous = earlier.last { $0.estimatedOneRM != nil }
                parts.mainLifts.append(MainLift(
                    id: exercise.id, name: exercise.name, topSet: topSet,
                    estimatedOneRM: current?.estimatedOneRM,
                    previousEstimatedOneRM: previous?.estimatedOneRM, previousDate: previous?.date,
                    firstWorkingSetRPE: current?.firstWorkingSetRPE, lastSetRPE: current?.lastSetRPE,
                    rpeDeviation: rpeByLift[exercise.id]
                ))
            }
            if let topSet, exercise.isLoaded { parts.loadedTopSets.append(topSet) }
        }
        return parts
    }

    /// The day's effective exercises with at least one performed set, each with its slots, in
    /// the day's slot order (an exercise planned twice keeps its first position).
    static func performedExercises(of day: TrainingDay) -> [(Exercise, [PlannedExercise])] {
        var order: [UUID] = []
        var byID: [UUID: (Exercise, [PlannedExercise])] = [:]
        for slot in day.sortedExercises where !slot.performedSets.isEmpty {
            guard let exercise = slot.effectiveExercise else { continue }
            if byID[exercise.id] == nil {
                order.append(exercise.id)
                byID[exercise.id] = (exercise, [])
            }
            byID[exercise.id]?.1.append(slot)
        }
        return order.compactMap { byID[$0] }
    }

    /// The top set of a loaded exercise's performed sets (slot order, then set order) and how
    /// many sets were done at its weight; nil for anything without weight.
    static func topSet(
        of performed: [LoggedSet], exercise: Exercise, axis: LiftProgression.LiftAxis
    ) -> TopSet? {
        guard axis.isLoaded, axis.target != .time,
              let top = LiftProgression.firstWorkingSet(of: performed, axis: axis),
              top.weight > 0, top.reps > 0
        else { return nil }
        // Only sets that also reached the top set's reps, so "3 × 5" never claims a short set.
        let sets = performed.filter { $0.weight == top.weight && $0.reps >= top.reps }.count
        return TopSet(exerciseID: exercise.id, name: exercise.name, sets: sets, reps: top.reps, weight: top.weight)
    }

    /// A main lift's tracked-1RM record wins over a heaviest-weight record of the same exercise.
    static func record(
        for exercise: Exercise, current: ExerciseHistory.Point?, earlier: [ExerciseHistory.Point]
    ) -> Record? {
        guard let current else { return nil }
        if current.isRecord {
            return Record(id: exercise.id, name: exercise.name, kind: .estimatedOneRM(current.estimatedOneRM))
        }
        guard let weight = current.topWeight, let reps = current.topReps,
              let earlierBest = earlier.compactMap(\.topWeight).max(),
              weight > earlierBest
        else { return nil }
        return Record(id: exercise.id, name: exercise.name, kind: .heaviestWeight(weight, reps: reps))
    }

    static func verdict(full: Int, compared: Int) -> PlanVerdict? {
        guard compared > 0 else { return nil }
        return full == compared ? .allSetsFull : .setsFull(full: full, compared: compared)
    }
}
