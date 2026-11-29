import Foundation

/// Presents the stored (possibly un-normalized) muscle-group shares as integer-percent rows
/// summing to exactly 100 %, heaviest-first. Rounding drift is absorbed by the largest row so
/// the result always sums to 100. Empty shares ⇒ no rows (unassigned).
nonisolated public enum MuscleShareNormalizer {
    public struct Row: Equatable, Sendable {
        public var group: MuscleGroup
        public var percent: Int

        public init(group: MuscleGroup, percent: Int) {
            self.group = group
            self.percent = percent
        }
    }

    public static func rows(from shares: [MuscleGroup: Double]) -> [Row] {
        let total = shares.values.reduce(0, +)
        guard total > 0 else { return [] }
        var rows = shares
            .map { Row(group: $0.key, percent: max(1, Int((($0.value / total) * 100).rounded()))) }
            .sorted {
                ($0.percent, MuscleGroup.allCases.firstIndex(of: $1.group) ?? 0)
                    > ($1.percent, MuscleGroup.allCases.firstIndex(of: $0.group) ?? 0)
            }
        let drift = 100 - rows.reduce(0) { $0 + $1.percent }
        if drift != 0, let first = rows.indices.first {
            rows[first].percent = max(1, rows[first].percent + drift)
        }
        return rows
    }
}
