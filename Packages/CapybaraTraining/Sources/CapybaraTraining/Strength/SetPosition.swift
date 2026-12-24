import Foundation

/// Where a set stands in its day (issue #1091): how many sets of the same exercise come before
/// it, which the planned weight of a later set and the reading of a logged one take into account
/// (`LoadCurve.fraction(reps:rpe:priorSets:)`), and whether its day carries a rating per set.
nonisolated public enum SetPosition {

    /// The sets of `exercise`'s performed exercise that come before row `index` of the slot on
    /// its day: the slot's rows before it, and the rows of the same exercise in earlier slots of
    /// the day (their performed rows once the slot is skipped). Only a row planned with a target
    /// RPE counts, so a ramp-up row planned without one tires nothing; a row checked off as
    /// skipped doesn't count either. A slot without a day counts only its own rows. How heavy
    /// those sets were doesn't matter, nor how long the rest was: the logged data showed no
    /// effect of the rest.
    public static func priorSets(beforeRow index: Int, of exercise: PlannedExercise) -> Int {
        let own = rows(of: exercise, before: index)
        guard let day = exercise.day, let performed = exercise.effectiveExercise?.id else { return own }
        var earlier = 0
        for slot in day.sortedExercises {
            if slot.id == exercise.id { break }
            guard slot.effectiveExercise?.id == performed else { continue }
            earlier += rows(of: slot, before: nil)
        }
        return own + earlier
    }

    /// The rows of `slot` before row `index` (all of them for nil) that count as sets before.
    private static func rows(of slot: PlannedExercise, before index: Int?) -> Int {
        let skippedSlot = slot.status == .skipped
        let logged = Dictionary(slot.loggedSets.map { ($0.setIndex, $0) }, uniquingKeysWith: { first, _ in first })
        let count = index ?? max(slot.resolvedSetPlans.count, (slot.loggedSets.map(\.setIndex).max() ?? -1) + 1)
        var result = 0
        for row in 0..<max(count, 0) {
            let set = logged[row]
            // A row keeps its own place in the plan after a set before it was deleted (review 17).
            guard (set.map { slot.plan(for: $0) } ?? slot.plan(forSet: row)).rpe > 0 else { continue }
            if let set, isSkippedOff(set) { continue }
            // A skipped slot counts only what was lifted in it.
            if skippedSlot, index == nil, set.map({ $0.isSkipped }) ?? true { continue }
            result += 1
        }
        return result
    }

    /// A row checked off without a value: it was skipped, not lifted.
    private static func isSkippedOff(_ set: LoggedSet) -> Bool {
        set.completedAt != nil && set.isSkipped
    }

    /// Whether a day's ratings are per set (issue #1091): every day logged in the app. A day that
    /// came from a history file or a scanned weekly sheet is told apart by what those imports
    /// write and the app never does: the day was never started (`startedAt` nil), and every
    /// logged set (`completedAt`, one per set) sits a whole number of minutes from the day's noon
    /// (they stamp the sets one minute apart; a set logged in the app carries its seconds). Such
    /// records often hold one rating for a whole row of equal sets, so they say nothing about
    /// how the sets of a row differ. Rows never logged (no `completedAt`) don't count; a day
    /// without a logged set counts as rated per set.
    public static func isRatedPerSet(
        startedAt: Date?, date: Date, completedAt: [Date?], calendar: Calendar = .current
    ) -> Bool {
        let stamps = completedAt.compactMap { $0 }
        guard startedAt == nil, !stamps.isEmpty else { return true }
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        for stamp in stamps {
            let offset = stamp.timeIntervalSince(noon)
            guard abs(offset) < 86_400, abs(offset.remainder(dividingBy: 60)) < 0.001 else { return true }
        }
        return false
    }
}

public extension TrainingDay {

    /// Whether the day's ratings are per set (`SetPosition.isRatedPerSet`, issue #1091).
    func isRatedPerSet(calendar: Calendar = .current) -> Bool {
        SetPosition.isRatedPerSet(
            startedAt: startedAt, date: date, completedAt: exercises.flatMap(\.loggedSets).map(\.completedAt),
            calendar: calendar
        )
    }
}
