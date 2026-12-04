import Foundation

/// Per-muscle drill-down over an already-computed `TonnageDistribution.Result` (issue #297): for
/// one muscle group, the exercises that feed it and each one's share of that group's tonnage —
/// the data the tonnage sheet's per-muscle half sheet draws.
///
/// The attribution reads `Result.links`, **not** `ExerciseSlice.groupIndex`. `groupIndex` is an
/// exercise's *dominant* muscle group only, so a lift split 60/40 across two groups would surface
/// under just one of them; `links` carries the full cross-group split (one link per (group,
/// exercise) share), so that same lift correctly appears in *both* groups' breakdowns with its
/// partial tonnage. The links into a group sum exactly to the group's `GroupSlice.tonnage` — both
/// derive from `exercise tonnage × normalized share` (for hard sets, issue #862: `hard sets × set
/// credit`) — so each contribution's `share` is a true fraction (0…1) of the group total.
///
/// Pure math over the value-type `Result` (no `@Model` access), mirroring the sibling strength
/// engines' display-only derivations.
public enum MuscleGroupBreakdown {

    /// One exercise's contribution to a single muscle group: its `tonnage` attributed to *this*
    /// group (the exercise's total tonnage times its share of the group) and that tonnage as a
    /// `share` (0…1) of the group total.
    public struct Contribution: Equatable {
        public var exerciseId: UUID
        public var name: String
        public var tonnage: Double
        public var share: Double
    }

    /// The exercises contributing tonnage to `result.groups[groupIndex]`, heaviest attributed
    /// tonnage first (name as the deterministic tie-break). Empty when the index is out of range or
    /// the group bears no tonnage — e.g. the strain-only "No group" bucket, whose members reach the
    /// distribution through strain alone and so carry no tonnage link.
    public static func contributions(
        in result: TonnageDistribution.Result,
        groupIndex: Int
    ) -> [Contribution] {
        guard result.groups.indices.contains(groupIndex) else { return [] }
        let groupTotal = result.groups[groupIndex].tonnage
        guard groupTotal > 0 else { return [] }

        return result.links
            .filter { $0.groupIndex == groupIndex }
            .compactMap { link -> Contribution? in
                guard result.exercises.indices.contains(link.exerciseIndex) else { return nil }
                let exercise = result.exercises[link.exerciseIndex]
                return Contribution(
                    exerciseId: exercise.exerciseId,
                    name: exercise.name,
                    tonnage: link.tonnage,
                    share: link.tonnage / groupTotal
                )
            }
            .sorted { lhs, rhs in
                lhs.tonnage == rhs.tonnage ? lhs.name < rhs.name : lhs.tonnage > rhs.tonnage
            }
    }
}
