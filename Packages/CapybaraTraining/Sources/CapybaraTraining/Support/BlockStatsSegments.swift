import Foundation

/// The Statistics screen's four peer segments: **Plan vs. actual** (the `PlanAdherence` KPI tiles
/// with the per-day grid below them — issue #505 merged the former Daily and Plan segments, which
/// asked the same question twice), **Distribution** (the muscle-group split), **e1RM** (the
/// estimated 1RM per main lift over the block — issue #504 replaced the former Trend of tonnage
/// and average RPE over every exercise, which said nothing about progress) and **Exercise**
/// (per-exercise plan-vs-actual trend, `LiftProgression`).
///
/// Plan vs. actual and e1RM both need logged days (`PlanAdherence`'s resolved days), so both
/// vanish together for a block still in Planning or with nothing resolved yet; Distribution and
/// Exercise are always present (Distribution has its own empty states, Exercise reads the block's
/// plan directly).
nonisolated public enum BlockStatsSegment: Hashable, Sendable {
    case planVsActual, distribution, oneRM, exercise
}

nonisolated public enum BlockStatsSegments {

    /// The segments a block can show, in display order — never empty.
    public static func available(isInPlanning: Bool, hasResolvedDays: Bool) -> [BlockStatsSegment] {
        guard !isInPlanning, hasResolvedDays else {
            return [.distribution, .exercise]
        }
        return [.planVsActual, .distribution, .oneRM, .exercise]
    }

    /// Clamps a selection to what is actually available: an unavailable or absent selection
    /// resolves to the first available segment. Consequence: the screen opens on Plan vs. actual
    /// for a block with logged days, and on Distribution for a Planning block.
    public static func resolve(
        selected: BlockStatsSegment?, isInPlanning: Bool, hasResolvedDays: Bool
    ) -> BlockStatsSegment {
        let options = available(isInPlanning: isInPlanning, hasResolvedDays: hasResolvedDays)
        if let selected, options.contains(selected) {
            return selected
        }
        // `available` never returns empty, so this is always a valid segment.
        return options[0]
    }
}
