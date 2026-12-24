import Foundation

/// The heading every page of a day shares (issue #1032): a strength day's name and the figures
/// its chips show. The app draws the heading (`DayPageHeader`); the rules live here so they are
/// tested.
public enum DayHeading {

    // MARK: - Name

    /// What a strength day is called: its main lifts, or plainly "Strength".
    nonisolated public enum StrengthName: Equatable, Sendable {
        /// The first main lifts in the order of the day and how many more there are.
        case lifts([String], more: Int)
        /// A day without a main lift.
        case strength
    }

    /// The most main lifts the name spells out.
    public static let maxNamedLifts = 3

    /// The name from the main lifts' names in the order of the day: each once, at most
    /// `maxNamedLifts`, then the number of the rest.
    public static func strengthName(mainLifts names: [String]) -> StrengthName {
        var seen = Set<String>()
        let unique = names.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !unique.isEmpty else { return .strength }
        return .lifts(Array(unique.prefix(maxNamedLifts)), more: max(0, unique.count - maxNamedLifts))
    }

    /// A day's name from the exercises it trains (an exercise replaced in the gym by what was
    /// done instead).
    public static func strengthName(of day: TrainingDay) -> StrengthName {
        strengthName(mainLifts: day.sortedExercises.compactMap { slot in
            guard let exercise = slot.effectiveExercise, exercise.kind == .mainLift else { return nil }
            return exercise.name
        })
    }

    // MARK: - Chips

    /// How a strength day ended.
    nonisolated public enum Outcome: Equatable, Sendable {
        case done, skipped
    }

    /// The figures in a strength day's chips.
    nonisolated public struct StrengthFigures: Equatable, Sendable {
        public var exercises: Int
        public var sets: Int
        /// In kilograms; nil when there is none (only bodyweight work, nothing lifted yet).
        public var tonnage: Double?
        /// nil while the day is still planned.
        public var outcome: Outcome?

        public init(exercises: Int, sets: Int, tonnage: Double?, outcome: Outcome?) {
            self.exercises = exercises
            self.sets = sets
            self.tonnage = tonnage
            self.outcome = outcome
        }
    }

    /// A planned day: every exercise and its planned sets, with the tonnage the plan comes to
    /// (worked out by the caller, which knows the suggested weights).
    public static func plannedFigures(of day: TrainingDay, plannedTonnage: Double) -> StrengthFigures {
        let exercises = day.sortedExercises
        return StrengthFigures(
            exercises: exercises.count,
            sets: exercises.reduce(0) { $0 + max($1.plannedSets, 0) },
            tonnage: plannedTonnage > 0 ? plannedTonnage : nil,
            outcome: nil
        )
    }

    /// A trained or skipped day: the exercises that weren't skipped or hold a done set (one
    /// skipped halfway keeps the sets logged before, as the statistics count them), the sets done
    /// and their tonnage.
    public static func trainedFigures(of day: TrainingDay) -> StrengthFigures {
        let exercises = day.sortedExercises.filter { $0.status != .skipped || !$0.performedSets.isEmpty }
        let tonnage = exercises.reduce(0) { $0 + $1.tonnage }
        let outcome: Outcome? = switch day.status {
        case .completed: .done
        case .skipped: .skipped
        default: nil
        }
        return StrengthFigures(
            exercises: exercises.count,
            sets: exercises.reduce(0) { $0 + $1.performedSets.count },
            tonnage: tonnage > 0 ? tonnage : nil,
            outcome: outcome
        )
    }
}
