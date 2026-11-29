import Foundation

/// What the preview of a history file shows before the import (issue #590): per block its span
/// and counts, the exercises it creates, and the heaviest set of every main lift — the personal
/// bests the old records bring along. Pure values, built from a validated file and the library.
nonisolated public struct InterchangeHistorySummary: Equatable, Sendable {
    nonisolated public struct Block: Equatable, Sendable {
        public var name: String
        public var firstDay: Date
        public var lastDay: Date
        public var weeks: Int
        public var trainedDays: Int
        public var skippedDays: Int
        public var sets: Int
    }

    /// The heaviest performed set of a main lift in the file (ties: more reps).
    nonisolated public struct TopSet: Equatable, Sendable {
        public var exerciseName: String
        public var weightKg: Double
        public var reps: Int
        public var date: Date
    }

    public var source: String?
    public var blocks: [Block]
    public var newExerciseNames: [String]
    public var topSets: [TopSet]
    public var warnings: [InterchangePlanIssue]

    public var totalSets: Int { blocks.reduce(0) { $0 + $1.sets } }
    public var totalTrainedDays: Int { blocks.reduce(0) { $0 + $1.trainedDays } }
    public var firstDay: Date? { blocks.map(\.firstDay).min() }
    public var lastDay: Date? { blocks.map(\.lastDay).max() }

    public init(_ validated: InterchangeValidatedHistory, library: InterchangePlanLibrary) {
        let plan = validated.plan
        let trimmedSource = plan.source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        source = trimmedSource.isEmpty ? nil : trimmedSource
        warnings = validated.warnings
        newExerciseNames = (plan.newExercises ?? []).map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        blocks = plan.blocks.compactMap { block in
            let days = block.weeks.flatMap(\.days)
            guard let first = days.map(\.date).min(), let last = days.map(\.date).max() else { return nil }
            return Block(
                name: block.name.trimmingCharacters(in: .whitespacesAndNewlines),
                firstDay: first, lastDay: last, weeks: block.weeks.count,
                trainedDays: days.filter { !$0.isSkipped }.count,
                skippedDays: days.filter(\.isSkipped).count,
                sets: days.flatMap { $0.exercises ?? [] }.reduce(0) { $0 + $1.sets.count }
            )
        }
        topSets = Self.topSets(plan, library: library)
    }

    /// Per main lift (existing or new) its heaviest set, in first-appearance order.
    private static func topSets(_ plan: InterchangeHistoryPlan, library: InterchangePlanLibrary) -> [TopSet] {
        let newMainLifts = Dictionary(
            (plan.newExercises ?? []).filter { $0.kind == .mainLift }.map { ($0.key, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        var order: [String] = []
        var best: [String: TopSet] = [:]
        for day in plan.allDays where !day.isSkipped {
            for slot in day.exercises ?? [] {
                let name: String?
                if let id = slot.exerciseId, let info = library.exercise(id: id), info.kind == .mainLift {
                    name = info.name
                } else if let key = slot.newExerciseKey {
                    name = newMainLifts[key]
                } else {
                    name = nil
                }
                guard let name else { continue }
                for set in slot.sets {
                    guard let weight = set.weight, weight > 0, let reps = set.reps, reps > 0 else { continue }
                    let candidate = TopSet(exerciseName: name, weightKg: weight, reps: reps, date: day.date)
                    guard let current = best[name] else {
                        order.append(name)
                        best[name] = candidate
                        continue
                    }
                    if (weight, reps) > (current.weightKg, current.reps) { best[name] = candidate }
                }
            }
        }
        return order.compactMap { best[$0] }
    }
}
