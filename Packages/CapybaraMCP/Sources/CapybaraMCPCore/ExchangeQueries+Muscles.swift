import CapybaraTraining
import Foundation

/// Issue #862: hard sets per muscle and the systemic load per week, done and planned, as
/// `calculation-rules.md` › "Systemic load and set credit" defines them and the app's statistics
/// count hard sets: a week is a cycle; a hard set has an RPE of at least 7 (a done set without a
/// logged RPE counts with its planned one, an extra set with the slot's first); done sets count
/// only on completed days; a swapped slot counts plan and sets for the exercise performed.
extension ExchangeQueries {

    /// One training week (a cycle) and what its hard sets add up to.
    struct MuscleWeek {
        var weekStart: Date
        var block: String
        var week: String
        var hardSets: [MuscleGroup: Double] = [:]
        var plannedHardSets: [MuscleGroup: Double] = [:]
        var systemicLoad = 0.0
        var plannedSystemicLoad = 0.0
    }

    /// The lowest RPE of a hard set, as the app's statistics count it (`TonnageDistribution`).
    static let hardSetMinimumRPE = 7.0

    /// The columns of `weekly_series`' muscle table.
    static let muscleWeekColumns = [
        "weekStart", "block", "week", "systemicLoad", "plannedSystemicLoad", "hardSets", "plannedHardSets"
    ]

    /// Every training week whose first day lies in `range`, oldest first, and how many earlier
    /// weeks were left out.
    func muscleWeeks(in range: ClosedRange<Date>) -> (weeks: [MuscleWeek], earlier: Int) {
        var weeks: [MuscleWeek] = []
        var earlier = 0
        for block in data.trainingBlocks {
            for cycle in block.cycles {
                let strengthDays = cycle.days.filter { !ExchangeData.isRide($0) }
                guard let start = cycle.days.map(\.date).min(), !strengthDays.isEmpty else { continue }
                guard range.contains(start) else {
                    if start < range.lowerBound { earlier += 1 }
                    continue
                }
                var week = MuscleWeek(weekStart: start, block: block.name, week: cycle.name)
                for day in strengthDays {
                    for slot in day.exercises ?? [] {
                        add(slot, completed: day.status == .completed, to: &week)
                    }
                }
                weeks.append(week)
            }
        }
        return (weeks.sorted { $0.weekStart < $1.weekStart }, earlier)
    }

    /// Adds a slot's planned hard sets and, on a completed day, its done ones, both for the
    /// exercise performed (the planned one unless the slot was swapped), as the app counts them.
    private func add(_ slot: ExchangeData.Slot, completed: Bool, to week: inout MuscleWeek) {
        guard let exercise = ExchangeData.performedExerciseId(slot).flatMap(data.exercise(id:)) else { return }
        let plannedRpes = data.plannedSets(slot).map { Self.rpe($0) }
        for rpe in plannedRpes {
            tally(exercise, rpe: rpe, into: &week.plannedHardSets, load: &week.plannedSystemicLoad)
        }
        guard completed else { return }
        for set in data.loggedSets(slot) where ExchangeData.isPerformed(set) {
            // An extra set beyond the plan falls back to the slot's first planned set.
            let plannedRpe = set.int("setIndex").flatMap {
                plannedRpes.indices.contains($0) ? plannedRpes[$0] : plannedRpes.first.flatMap { $0 }
            }
            tally(exercise, rpe: Self.rpe(set) ?? plannedRpe, into: &week.hardSets, load: &week.systemicLoad)
        }
    }

    private func tally(
        _ exercise: ExchangeData.Exercise, rpe: Double?,
        into credits: inout [MuscleGroup: Double], load: inout Double
    ) {
        guard let rpe, rpe >= Self.hardSetMinimumRPE else { return }
        for (muscle, credit) in exercise.setCredits {
            credits[muscle, default: 0] += credit
        }
        load += SystemicLoad.setLoad(systemicLoad: exercise.systemicLoad ?? 0, rpe: rpe)
    }

    /// A set's RPE; 0 means "none" (history imported without one).
    private static func rpe(_ set: ExchangeData.Row) -> Double? {
        set.double("rpe").flatMap { $0 > 0 ? $0 : nil }
    }

    /// The muscle table of `weekly_series`: one row per week, the credits as an object per
    /// muscle slug (muscles without a hard set left out), the loads rounded to two decimals.
    func muscleTable(_ weeks: [MuscleWeek]) -> [JSONValue] {
        weeks.map { week in
            .array([
                dayLabel(week.weekStart),
                .string(week.block),
                .string(week.week),
                .decimal((week.systemicLoad * 100).rounded() / 100),
                .decimal((week.plannedSystemicLoad * 100).rounded() / 100),
                Self.creditObject(week.hardSets),
                Self.creditObject(week.plannedHardSets)
            ])
        }
    }

    static func creditObject(_ credits: [MuscleGroup: Double]) -> JSONValue {
        .object(Dictionary(
            uniqueKeysWithValues: credits.filter { $0.value > 0 }.map { ($0.key.rawValue, JSONValue.decimal($0.value)) }
        ))
    }

    /// Whether the export carries the systemic load (exports before issue #862 don't).
    var hasSystemicLoad: Bool {
        data.context.columns.exercises.contains("systemicLoad")
    }
}
