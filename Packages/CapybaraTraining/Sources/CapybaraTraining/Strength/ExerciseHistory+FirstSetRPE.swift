import Foundation

/// "RPE of the first working set at the same weight" over time (issue #520, review section 8,
/// figure 2): when the same weight feels easier week after week, the lifter is getting stronger
/// even before the estimated 1RM moves. The first working set is the day's form, comparable from
/// week to week (`LiftProgression.firstWorkingSet`, #504).
extension ExerciseHistory {

    /// The days on which the top set was `weightKg` × `reps` and its first working set carried an
    /// RPE. Same weight and same reps, so a falling RPE really means the set got easier.
    nonisolated public struct FirstSetRPESeries: Equatable {
        public var weightKg: Double
        public var reps: Int
        public var points: [Point]
    }

    nonisolated private struct WeightReps: Hashable {
        var weight: Double
        var reps: Int
    }

    /// The series at the weight × reps trained most often with a rated first working set (ties:
    /// the one used most recently); nil when none was trained on two such days.
    nonisolated public static func firstSetRPESeries(_ points: [Point]) -> FirstSetRPESeries? {
        let rated = points.filter { $0.topWeight != nil && $0.topReps != nil && $0.firstWorkingSetRPE != nil }
        let byWeight = Dictionary(grouping: rated) { WeightReps(weight: $0.topWeight ?? 0, reps: $0.topReps ?? 0) }
        let best = byWeight.max { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
            let lhsLast = lhs.value.map(\.date).max() ?? .distantPast
            let rhsLast = rhs.value.map(\.date).max() ?? .distantPast
            return lhsLast < rhsLast
        }
        guard let best, best.value.count >= 2 else { return nil }
        return FirstSetRPESeries(
            weightKg: best.key.weight, reps: best.key.reps, points: best.value.sorted { $0.date < $1.date }
        )
    }
}
