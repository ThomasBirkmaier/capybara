import Foundation

/// Turns a finished strength day into the `FitWorkout` the FIT export (issue #445) writes, so the
/// day lands on Strava as a Weight Training activity with every set.
///
/// - **Window.** The start comes from `CalendarEventWindow.resolvedStart` (the stamped
///   `startedAt`, or the documented estimate for an older day), unrounded and unbuffered; the end
///   is the last exported set (else start + duration). Moving time is `durationSeconds`, which is
///   pause-aware.
/// - **Sets.** Every performed set of every exercise that wasn't skipped, in the order the sets
///   were checked off. A set has no recorded start, so its working time is estimated: the held
///   duration for a time-targeted set, else `secondsPerRep` per rep — never more than the time
///   since the previous set ended. The gap between two sets becomes a rest set, which is how
///   Strava shows rest.
/// - **Load.** Weight in kg for a loaded set and the added weight for bodyweight + weight; none
///   for plain bodyweight, or for an added weight of 0.
/// - **Exercise.** The swapped-in exercise when the athlete swapped, mapped through
///   `FitExerciseMapping` (`.unknown` for user-created exercises).
public enum StrengthFitBuilder {

    /// Estimated working time per repetition, in seconds.
    public static let secondsPerRep: Double = 3

    /// The day as a workout; nil unless the day is completed and its start resolves.
    public static func workout(for day: TrainingDay) -> FitWorkout? {
        guard day.status == .completed,
              let resolvedStart = CalendarEventWindow.resolvedStart(
                startedAt: day.startedAt, latestCompletedAt: day.latestCompletedAt,
                durationSeconds: day.durationSeconds
              ) else { return nil }

        let sets = workoutSets(of: day, sessionStart: resolvedStart)
        let start = min(resolvedStart, sets.first?.start ?? resolvedStart)
        // The last exported set, not `latestCompletedAt`: that also covers sets of a skipped
        // exercise, which the file leaves out.
        let end = max(sets.last?.end ?? resolvedStart.addingTimeInterval(day.durationSeconds ?? 0), start)
        guard end > start else { return nil }

        let elapsed = end.timeIntervalSince(start)
        return FitWorkout(
            activity: .strengthTraining,
            start: start,
            end: end,
            timerSeconds: day.durationSeconds.map { min($0, elapsed) },
            sets: sets
        )
    }

    /// The share file name, e.g. `capybara-strength-2026-11-22.fit` — the date the session
    /// started (its resolved start, else the planned date) in `calendar`'s time zone, so it
    /// matches the activity's own start on Strava.
    public static func fileName(for day: TrainingDay, calendar: Calendar = .current) -> String {
        let trained = CalendarEventWindow.resolvedStart(
            startedAt: day.startedAt, latestCompletedAt: day.latestCompletedAt,
            durationSeconds: day.durationSeconds
        ) ?? day.date
        let parts = calendar.dateComponents([.year, .month, .day], from: trained)
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "capybara-strength-\(date).fit"
    }

    // MARK: - Sets

    private struct PerformedSet {
        let completedAt: Date
        let exercise: Exercise?
        let set: LoggedSet
    }

    /// Working sets with rest sets between them, in check-off order.
    private static func workoutSets(of day: TrainingDay, sessionStart: Date) -> [FitWorkout.WorkoutSet] {
        let performed = day.sortedExercises
            .filter { $0.status != .skipped }
            .flatMap { planned in
                planned.performedSets.compactMap { set in
                    set.completedAt.map {
                        PerformedSet(completedAt: $0, exercise: planned.effectiveExercise, set: set)
                    }
                }
            }
            .enumerated()
            .sorted { ($0.element.completedAt, $0.offset) < ($1.element.completedAt, $1.offset) }
            .map { $0.element }

        var result: [FitWorkout.WorkoutSet] = []
        var previousEnd: Date?
        for entry in performed {
            // The earliest a set may start: right after the previous one, or — for the first —
            // at the session start. An estimated session start that lands after the first
            // check-off (an older day's fallback) is no bound; the workout then starts earlier.
            let estimatedStart = entry.completedAt.addingTimeInterval(-workingSeconds(entry))
            let earliestStart = previousEnd ?? (sessionStart <= entry.completedAt ? sessionStart : nil)
            let setStart = earliestStart.map { max(estimatedStart, $0) } ?? estimatedStart
            if let previousEnd, setStart > previousEnd {
                result.append(.init(
                    kind: .rest, start: previousEnd, durationSeconds: setStart.timeIntervalSince(previousEnd)
                ))
            }
            result.append(activeSet(entry, start: setStart))
            previousEnd = max(entry.completedAt, setStart)
        }
        return result
    }

    private static func workingSeconds(_ entry: PerformedSet) -> Double {
        if entry.exercise?.target == .time {
            return max(0, entry.set.durationSeconds ?? 0)
        }
        return Double(max(0, entry.set.reps)) * secondsPerRep
    }

    private static func activeSet(_ entry: PerformedSet, start: Date) -> FitWorkout.WorkoutSet {
        let exercise = entry.exercise
        let isTimed = exercise?.target == .time
        let weight: Double?
        switch exercise?.load ?? .loaded {
        case .loaded, .bodyweightPlus: weight = entry.set.weight > 0 ? entry.set.weight : nil
        case .bodyweight: weight = nil
        }
        return FitWorkout.WorkoutSet(
            kind: .active,
            start: start,
            durationSeconds: max(0, entry.completedAt.timeIntervalSince(start)),
            repetitions: isTimed || entry.set.reps <= 0 ? nil : entry.set.reps,
            weightKg: weight,
            category: FitExerciseMapping.category(forCatalogKey: exercise?.catalogKey)
        )
    }
}
