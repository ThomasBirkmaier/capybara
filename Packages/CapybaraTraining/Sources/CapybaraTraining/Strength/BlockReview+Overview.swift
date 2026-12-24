import Foundation

/// The block page at a glance (issue #980): four figures that are defined for every block, however
/// many lifts, variations or training days a week it has, each with the list behind it.
///
/// - **Sessions**: the block's weeks as `BlockWeekStrip` lays them out (strength days and rides,
///   done, skipped or open), the skipped days, and the mean of sessions per week.
/// - **Progress**: main lifts with their variations, and accessories, always apart. A main lift or
///   variation compares its running 1RM estimate after its first and its last day of the block
///   (`liftChange`, issue #745); without rated sets it falls back to the top-set comparison the
///   accessories use: the first against the last day outside deload weeks, by an Epley value of
///   the top set for loaded exercises, by the most reps for bodyweight ones and by the longest hold
///   for timed ones. A change counts as up or down from 2 %, the threshold the six-week trends of
///   the Progress tab use (`ProgressTrend.changeThreshold`).
/// - **Effort**: logged against planned RPE per group over every rated set, per week and per
///   exercise (`PlanAdherence`).
public extension BlockReview {

    /// The two groups the page never mixes: main lifts with their variations, and accessories.
    typealias Group = PlanAdherence.RPEGroup

    /// Whether an exercise got stronger over the block.
    nonisolated enum Direction: Equatable, Sendable {
        case rising, flat, falling
    }

    /// One reading an exercise's change compares.
    nonisolated enum ProgressReading: Equatable, Sendable {
        /// The running 1RM estimate in kilograms.
        case estimate(Double)
        /// The day's top set (loaded).
        case topSet(weight: Double, reps: Int)
        /// The most reps in one set (bodyweight).
        case reps(Int)
        /// The day's top added weight and its reps (bodyweight + weight, review 53).
        case addedWeight(weight: Double, reps: Int)
        /// The longest hold in seconds (timed).
        case hold(Double)

        /// The number the change is taken on: an Epley 1RM for a top set (so 20 kg × 12 → 25 kg × 6
        /// is no loss), else the reading itself.
        public var value: Double {
            switch self {
            case .estimate(let kilograms): kilograms
            case .topSet(let weight, let reps): weight * (1 + Double(reps) / 30)
            case .reps(let reps): Double(reps)
            case .addedWeight(let weight, _): weight
            case .hold(let seconds): seconds
            }
        }

        /// Both readings are of the same kind, so their values compare.
        func isComparable(to other: ProgressReading) -> Bool {
            switch (self, other) {
            case (.estimate, .estimate), (.topSet, .topSet), (.reps, .reps), (.hold, .hold),
                 (.addedWeight, .addedWeight): true
            default: false
            }
        }
    }

    /// One exercise's change from the start to the end of the block.
    nonisolated struct ExerciseChange: Equatable, Identifiable, Sendable {
        /// The effective `Exercise.id`.
        public var id: UUID
        public var name: String
        public var group: Group
        /// A variation of a main lift (only in `.main`).
        public var isVariation: Bool
        public var start: ProgressReading
        public var end: ProgressReading

        public init(
            id: UUID, name: String, group: Group, isVariation: Bool, start: ProgressReading, end: ProgressReading
        ) {
            self.id = id
            self.name = name
            self.group = group
            self.isVariation = isVariation
            self.start = start
            self.end = end
        }

        /// End against start as a share of the start (+0.04 = +4 %); nil without a start value.
        /// Bodyweight + weight ranks by added weight, then reps (review 53): the change of the
        /// added weight, or of the reps when the added weight stayed.
        public var relativeChange: Double? {
            if case .addedWeight(let startWeight, let startReps) = start,
               case .addedWeight(let endWeight, let endReps) = end {
                if endWeight != startWeight { return (endWeight - startWeight) / startWeight }
                guard startReps > 0 else { return nil }
                return Double(endReps - startReps) / Double(startReps)
            }
            let first = start.value
            guard first > 0 else { return nil }
            return (end.value - first) / first
        }

        public var direction: Direction {
            BlockReview.direction(of: relativeChange)
        }
    }

    /// Main lifts with variations and accessories, each sorted by change, largest first.
    nonisolated struct StrengthProgress: Equatable, Sendable {
        public var main: [ExerciseChange]
        public var accessories: [ExerciseChange]

        public init(main: [ExerciseChange] = [], accessories: [ExerciseChange] = []) {
            self.main = main
            self.accessories = accessories
        }

        public static let empty = StrengthProgress()
    }

    /// Logged against planned RPE over the block.
    struct Effort: Equatable {
        /// Mean over every rated main-lift and variation set; nil without one.
        public var main: Double?
        public var mainSets: Int
        /// The same over the accessory sets.
        public var accessory: Double?
        public var accessorySets: Int
        /// One entry per week of the block, deloads marked as on the rest of the page.
        public var weeks: [PlanAdherence.WeekRPE]
        /// Largest deviation first.
        public var exercises: [PlanAdherence.ExerciseRPE]

        public static let empty = Effort(
            main: nil, mainSets: 0, accessory: nil, accessorySets: 0, weeks: [], exercises: []
        )
    }

    /// A day of the block that was skipped.
    struct SkippedDay: Equatable, Identifiable {
        public var id: UUID
        public var date: Date
        /// Raw week name, possibly empty.
        public var weekName: String
        public var isRide: Bool
        /// The ride's name, or the day's first main lift or variation (else its first exercise);
        /// empty without either.
        public var title: String
    }

    /// The block's sessions week by week.
    struct Sessions: Equatable {
        public var strip: BlockWeekStrip.Strip
        /// Oldest first.
        public var skipped: [SkippedDay]
        /// Mean planned sessions per week (done, skipped and open alike) over the weeks that are no
        /// deload and hold a session; nil without such a week.
        public var perWeek: Double?

        public static let empty = Sessions(
            strip: BlockWeekStrip.strip(weeks: [], today: Date()), skipped: [], perWeek: nil
        )
    }

    /// From this relative change on an exercise counts as stronger or weaker.
    nonisolated static let progressThreshold = ProgressTrend.changeThreshold

    nonisolated static func direction(of relativeChange: Double?) -> Direction {
        guard let relativeChange else { return .flat }
        if relativeChange >= progressThreshold { return .rising }
        if relativeChange <= -progressThreshold { return .falling }
        return .flat
    }

    // MARK: - Building

    /// The top-set reading of a day: the top set when loaded, the top added weight with its reps
    /// for bodyweight + weight, else the most reps, else the longest hold.
    nonisolated static func topSetReading(_ point: ExerciseHistory.Point) -> ProgressReading? {
        if let weight = point.topWeight, weight > 0, let reps = point.topReps, reps > 0 {
            return .topSet(weight: weight, reps: reps)
        }
        if let weight = point.topAddedWeight, weight > 0, let reps = point.topReps, reps > 0 {
            return .addedWeight(weight: weight, reps: reps)
        }
        if let reps = point.maxReps, reps > 0 { return .reps(reps) }
        if let hold = point.longestHold, hold > 0 { return .hold(hold) }
        return nil
    }

    /// The first and the last top-set reading of `points` (the exercise's days in the block)
    /// outside `deloadDays`, of the kind the first one has; nil unless two different days carry
    /// one.
    nonisolated static func topSetChange(
        _ points: [ExerciseHistory.Point], deloadDays: Set<UUID>
    ) -> (start: ProgressReading, end: ProgressReading)? {
        let readings = points
            .filter { Set($0.dayIDs).isDisjoint(with: deloadDays) }
            .sorted { $0.date < $1.date }
            .compactMap { point in topSetReading(point).map { (date: point.date, reading: $0) } }
        guard let first = readings.first,
              let last = readings.last(where: { $0.reading.isComparable(to: first.reading) }),
              last.date > first.date
        else { return nil }
        return (first.reading, last.reading)
    }

    /// One exercise's change, or nil when it can't be told (warm-ups and the like, one day only).
    static func exerciseChange(
        of exercise: Exercise, lift: LiftChange?, inBlock: [ExerciseHistory.Point], deloadDays: Set<UUID>
    ) -> ExerciseChange? {
        guard let group = Group(exercise.kind) else { return nil }
        if group == .main, let lift, let start = lift.start, let end = lift.end, end.date > start.date {
            return ExerciseChange(
                id: exercise.id, name: exercise.name, group: group, isVariation: exercise.kind == .variation,
                start: .estimate(start.value), end: .estimate(end.value)
            )
        }
        guard let change = topSetChange(inBlock, deloadDays: deloadDays) else { return nil }
        return ExerciseChange(
            id: exercise.id, name: exercise.name, group: group, isVariation: exercise.kind == .variation,
            start: change.start, end: change.end
        )
    }

    /// Sorts each group by change, largest first, then by name.
    nonisolated static func progress(_ changes: [ExerciseChange]) -> StrengthProgress {
        let sorted = changes.sorted { lhs, rhs in
            let left = lhs.relativeChange ?? 0
            let right = rhs.relativeChange ?? 0
            if left != right { return left > right }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return StrengthProgress(
            main: sorted.filter { $0.group == .main },
            accessories: sorted.filter { $0.group == .accessory }
        )
    }

    /// The effort over `days`, its weeks from `cycles` with `deloadCycles` marked.
    static func effort(days: [TrainingDay], cycles: [TrainingCycle], deloadCycles: Set<UUID>) -> Effort {
        let exercises = PlanAdherence.rpeByExercise(days: days)
        let weeks = PlanAdherence.weeklyRPE(days: days, cycles: cycles).map { week in
            var marked = week
            marked.isDeload = deloadCycles.contains(week.id)
            return marked
        }
        func mean(_ group: Group) -> (value: Double?, sets: Int) {
            let entries = exercises.filter { $0.group == group }
            let sets = entries.reduce(0) { $0 + $1.ratedSets }
            guard sets > 0 else { return (nil, 0) }
            let sum = entries.reduce(0.0) { $0 + $1.rpeDeviation * Double($1.ratedSets) }
            return (sum / Double(sets), sets)
        }
        let main = mean(.main)
        let accessory = mean(.accessory)
        return Effort(
            main: main.value, mainSets: main.sets, accessory: accessory.value, accessorySets: accessory.sets,
            weeks: weeks, exercises: exercises
        )
    }

    /// The block's sessions: its strip with `deloadCycles` marked, the skipped days and the mean
    /// sessions per week.
    static func sessions(
        of block: TrainingBlock, deloadCycles: Set<UUID>, today: Date, calendar: Calendar
    ) -> Sessions {
        var strip = BlockWeekStrip.strip(block: block, today: today, calendar: calendar)
        for index in strip.weeks.indices {
            strip.weeks[index].isDeload = deloadCycles.contains(strip.weeks[index].id)
        }
        let skipped = block.allDays
            .filter { $0.status == .skipped }
            .sorted { $0.date < $1.date }
            .map { day in
                SkippedDay(
                    id: day.id, date: day.date, weekName: day.cycle?.name ?? "", isRide: day.isCycling,
                    title: skippedTitle(day)
                )
            }
        return Sessions(
            strip: strip, skipped: skipped, perWeek: sessionsPerWeek(strip.weeks, calendar: calendar)
        )
    }

    /// Mean sessions per seven days (issue #1101): the sessions of the weeks that are no deload
    /// and hold one, over how many weeks those span. A week of the plan counts as the days from
    /// its first to its last session in whole weeks, at least one: seven sessions over eleven days
    /// count as two weeks, where the count per week of the plan read seven. Rounded to whole
    /// weeks, so a session moved a day past the week's end, or a block that starts mid-week,
    /// still counts as one; nil without a session.
    nonisolated static func sessionsPerWeek(_ weeks: [BlockWeekStrip.Week], calendar: Calendar) -> Double? {
        var sessions = 0
        var spannedWeeks = 0
        for week in weeks where !week.isDeload {
            let days = week.entries.map { calendar.startOfDay(for: $0.date) }
            guard let first = days.min(), let last = days.max() else { continue }
            let span = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
            sessions += days.count
            spannedWeeks += max(1, Int((Double(span) / 7).rounded()))
        }
        guard spannedWeeks > 0 else { return nil }
        return Double(sessions) / Double(spannedWeeks)
    }

    private static func skippedTitle(_ day: TrainingDay) -> String {
        if day.isCycling { return day.rideName }
        let exercises = day.sortedExercises.compactMap(\.effectiveExercise)
        let lead = exercises.first { $0.kind == .mainLift || $0.kind == .variation } ?? exercises.first
        return lead?.name ?? ""
    }
}
