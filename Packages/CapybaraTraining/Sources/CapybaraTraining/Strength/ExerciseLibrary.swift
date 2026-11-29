import Foundation

/// The exercise-library filter: which exercises are selectable in the training planner/logger.
public enum ExerciseLibrary {

    /// The profile's exercises, restricted to the configured library category
    /// (`trainingRootCategoryId`) and its sub-categories. When no library category is configured —
    /// or the stored id no longer resolves to one of the profile's categories — falls back to
    /// *all* of the profile's exercises (the pre-library behaviour).
    public static func exercises(
        for profile: AthleteProfile?,
        allMetrics: [Exercise],
        allClusters: [ExerciseCategory]
    ) -> [Exercise] {
        let metrics = allMetrics.filter { $0.profile?.id == profile?.id }
        guard let rootId = profile?.trainingRootCategoryId,
              allClusters.contains(where: { $0.id == rootId && $0.profile?.id == profile?.id })
        else { return metrics }
        return metrics.filter { isInClusterSubtree($0, rootId: rootId) }
    }

    /// True when `metric`'s owning category is `rootId` or any descendant of it (walks the
    /// `parent` chain upward — cheap, the category tree is shallow). Cycle-safe: a visited set
    /// guards against a corrupt `parent` chain looping forever.
    private static func isInClusterSubtree(_ metric: Exercise, rootId: UUID) -> Bool {
        var category = metric.category
        var visited: Set<UUID> = []
        while let current = category, visited.insert(current.id).inserted {
            if current.id == rootId { return true }
            category = current.parent
        }
        return false
    }
}
