import Foundation

/// The pure logic behind the exercise picker (issue #522): instead of drilling through the
/// category tree, the picker shows the exercises the athlete used last and the ones of the
/// current block on top, then one search over the whole library with muscle-group filter chips.
/// Categories stay data (export, Claude) — they no longer drive navigation.
public enum ExercisePicking {

    /// How many "Recently used" rows the picker shows.
    public static let recentLimit = 8

    /// The library exercises the athlete performed most recently, newest first, at most `limit`.
    /// An exercise counts once a slot of it (planned as it and not substituted away, or
    /// substituted to it) has a performed (not skipped) set or sits on a completed day. Its recency is the latest
    /// logged set's `completedAt`, else the day's date.
    public static func recentlyUsed(in exercises: [Exercise], limit: Int = recentLimit) -> [Exercise] {
        let dated: [(exercise: Exercise, date: Date)] = exercises.compactMap { exercise in
            lastUse(of: exercise).map { (exercise, $0) }
        }
        return dated
            .sorted { lhs, rhs in
                lhs.date != rhs.date ? lhs.date > rhs.date : lhs.exercise.name < rhs.exercise.name
            }
            .prefix(max(0, limit))
            .map(\.exercise)
    }

    /// The latest moment `exercise` was performed, nil when it never was.
    static func lastUse(of exercise: Exercise) -> Date? {
        exercise.effectiveHistorySlots.compactMap { slot -> Date? in
            guard let day = slot.day else { return nil }
            // Skipped sets (`isSkipped`) don't count as having done the exercise.
            let logged = slot.performedSets.compactMap(\.completedAt).max()
            if let logged { return logged }
            return day.status == .completed ? day.date : nil
        }.max()
    }

    /// The distinct exercises of `block` (what each slot effectively trains, so a substitute
    /// counts), in plan order: by day, then by the day's exercise order. Only exercises that are
    /// in `exercises` (the selectable library) are returned. Empty without a block.
    public static func inBlock(_ block: TrainingBlock?, among exercises: [Exercise]) -> [Exercise] {
        guard let block else { return [] }
        let selectable = Set(exercises.map(\.id))
        var seen: Set<UUID> = []
        var result: [Exercise] = []
        for day in block.allDays where !day.isCycling {
            for slot in day.sortedExercises {
                guard let exercise = slot.effectiveExercise,
                      selectable.contains(exercise.id),
                      seen.insert(exercise.id).inserted else { continue }
                result.append(exercise)
            }
        }
        return result
    }

    /// Whether `exercise` trains `group` at all (a positive share).
    public static func trains(_ exercise: Exercise, _ group: MuscleGroup) -> Bool {
        (exercise.muscleShares[group] ?? 0) > 0
    }

    /// The muscle groups at least one of `exercises` trains, in `MuscleGroup` order — the filter
    /// chips the picker offers (no chip that would always show an empty list).
    public static func filterGroups(for exercises: [Exercise]) -> [MuscleGroup] {
        MuscleGroup.allCases.filter { group in exercises.contains { trains($0, group) } }
    }

    /// The library filtered by the search `query` (case- and diacritic-insensitive name match,
    /// see `ExerciseLibraryGrouping.search`) and the muscle `group` chip, alphabetical. An empty
    /// query with no chip returns the whole library, alphabetical.
    public static func filtered(
        _ exercises: [Exercise], query: String, group: MuscleGroup?
    ) -> [Exercise] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return exercises
            .filter { trimmed.isEmpty || $0.name.localizedStandardContains(trimmed) }
            .filter { exercise in group.map { trains(exercise, $0) } ?? true }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name a "Create “…”" row offers for `query`: the trimmed query, or nil when it's empty
    /// or an exercise of that name already exists (case-insensitive) — then the athlete picks
    /// that one instead of creating a duplicate.
    public static func creatableName(for query: String, in exercises: [Exercise]) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let exists = exercises.contains {
            $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(trimmed) == .orderedSame
        }
        return exists ? nil : trimmed
    }
}

/// The three questions of the quick "Create exercise" flow (issue #522): what a set records,
/// whether the exercise carries its own 1RM, and which muscles it trains. Everything else
/// (variation with factor, exact muscle shares, kind) lives behind "Advanced" in the full editor.
public struct QuickExerciseDraft: Equatable {

    /// What one set of the exercise records.
    public enum Measure: String, CaseIterable {
        /// Weight × reps (barbell, dumbbell, machine).
        case weight
        /// Bodyweight reps (pull-ups, push-ups).
        case bodyweight
        /// A held time (plank, stretch).
        case time
    }

    public var name: String
    public var measure: Measure
    /// Own 1RM: a main lift with weight suggestions and PR detection. Only meaningful for
    /// `.weight`; ignored otherwise.
    public var hasOneRM: Bool
    public var muscles: Set<MuscleGroup>

    public init(
        name: String, measure: Measure = .weight, hasOneRM: Bool = false, muscles: Set<MuscleGroup> = []
    ) {
        self.name = name
        self.measure = measure
        self.hasOneRM = hasOneRM
        self.muscles = muscles
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    /// The resulting kind: a main lift when it has an own 1RM and records weight, else an
    /// accessory (planned like one, weight entered manually or none).
    public var kind: ExerciseKind {
        measure == .weight && hasOneRM ? .mainLift : .accessory
    }

    public var target: SetTarget { measure == .time ? .time : .reps }

    public var load: SetLoad { measure == .weight ? .loaded : .bodyweight }

    /// Equal shares over the picked muscles (they need not sum to 1, see `Exercise.muscleShares`;
    /// equal shares keep the tonnage distribution fair). Empty ⇒ unassigned.
    public var muscleShares: [MuscleGroup: Double] {
        guard !muscles.isEmpty else { return [:] }
        let share = 1.0 / Double(muscles.count)
        return Dictionary(uniqueKeysWithValues: muscles.map { ($0, share) })
    }

    /// Writes the draft onto a fresh `exercise`. Target and load are stored only when they differ
    /// from the kind default, like the full editor does ("follow the kind default" stays nil).
    public func apply(to exercise: Exercise) {
        exercise.name = trimmedName
        exercise.kind = kind
        exercise.measurementTargetRaw = target == SetTarget.default(for: kind) ? nil : target.rawValue
        exercise.loadModeRaw = load == SetLoad.default(for: kind) ? nil : load.rawValue
        exercise.oneRMBaseExerciseId = nil
        exercise.oneRMFactor = nil
        exercise.muscleShares = muscleShares
    }
}
