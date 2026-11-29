#if DEBUG
import Foundation
import SwiftData
import CapybaraTraining

// MARK: - Earlier strength history

extension DemoSeed {
    /// Reps and RPE of one kind of day in the history block.
    private struct HistoryDay {
        var reps: Int
        var rpe: Double
        /// What the athlete logged, relative to the planned RPE.
        var feltOffset: Double
    }

    /// Twelve weeks of squat and bench before the other demo blocks, two days a week, the reps
    /// changing from day to day and the weights rising. The running 1RM estimate gets a curve to
    /// draw, and each lift enough measured days for its personal load curve: this athlete finds
    /// long sets a little harder than the RPE table says.
    static func seedStrengthHistory(
        of exercises: [Exercise], profile: AthleteProfile,
        endingBefore end: Date, context: ModelContext
    ) {
        let calendar = Calendar.current
        guard exercises.count > 1 else { return }
        let squat = exercises[0], bench = exercises[1]
        guard let start = calendar.date(byAdding: .day, value: -84, to: end) else { return }
        let cycle = makeBlock(historyBlockName, profile: profile, startDate: start, context: context)
        cycle.name = "W1–12"
        let kinds = [
            HistoryDay(reps: 8, rpe: 8, feltOffset: 0),
            HistoryDay(reps: 5, rpe: 8, feltOffset: 0.5),
            HistoryDay(reps: 6, rpe: 8.5, feltOffset: -0.5),
            HistoryDay(reps: 3, rpe: 9, feltOffset: 0),
            HistoryDay(reps: 6, rpe: 8, feltOffset: 0.5)
        ]
        let dayCount = 24
        for index in 0..<dayCount {
            let offset = (index / 2) * 7 + (index % 2) * 3
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let day = TrainingDay()
            day.date = date
            day.sortOrder = index
            day.status = .completed
            day.cycle = cycle
            context.insert(day)
            let kind = kinds[index % kinds.count]
            let progress = Double(index) / Double(dayCount - 1)
            let lifts = [(metric: squat, oneRepMax: 126 + 10 * progress), (metric: bench, oneRepMax: 90 + 6 * progress)]
            for (sortOrder, lift) in lifts.enumerated() {
                seedHistorySets(of: lift, kind: kind, sortOrder: sortOrder, into: day, context: context)
            }
        }
    }

    private static func seedHistorySets(
        of lift: (metric: Exercise, oneRepMax: Double), kind: HistoryDay,
        sortOrder: Int, into day: TrainingDay, context: ModelContext
    ) {
        let exercise = PlannedExercise()
        exercise.exercise = lift.metric
        exercise.plannedSets = 3
        exercise.plannedReps = kind.reps
        exercise.targetRPE = kind.rpe
        exercise.sortOrder = sortOrder
        exercise.day = day
        context.insert(exercise)
        let weight = historyWeight(oneRepMax: lift.oneRepMax, reps: kind.reps, rpe: kind.rpe)
        for index in 0..<3 {
            let set = LoggedSet()
            set.setIndex = index
            set.reps = kind.reps
            set.weight = weight
            // Each later set of the same weight feels half a point harder.
            set.rpe = min(10, kind.rpe + kind.feltOffset + 0.5 * Double(index))
            set.completedAt = day.date
            set.exercise = exercise
            context.insert(set)
        }
    }

    /// The bar weight for a set, from the RPE table bent by this athlete's slope of −0.08 and
    /// rounded to 2.5 kg.
    private static func historyWeight(oneRepMax: Double, reps: Int, rpe: Double) -> Double {
        let shares = [1, 0.955, 0.922, 0.892, 0.863, 0.837, 0.811, 0.786, 0.762, 0.739, 0.716, 0.694]
        let toFailure = min(max(Double(reps) + 10 - rpe, 1), Double(shares.count))
        let lower = Int(toFailure.rounded(.down))
        let upper = min(lower + 1, shares.count)
        let fraction = toFailure - Double(lower)
        let share = shares[lower - 1] + (shares[upper - 1] - shares[lower - 1]) * fraction
        let bent = share * exp(-0.08 * (toFailure - 1) / 10)
        return (oneRepMax * bent / 2.5).rounded() * 2.5
    }
}
#endif
