import Foundation

/// The name search behind the exercise picker and the 1RM candidates (the library itself is a
/// flat list since #522; the grouping that drove its drill-down is gone, issue #898).
public enum ExerciseLibraryGrouping {

    /// The flat search hits for `query`: every exercise whose name matches (case- and
    /// diacritic-insensitive, so "face pu" finds "Face Pull"), ordered like the catalog seed.
    /// An empty (or whitespace-only) query yields no hits.
    public static func search(in exercises: [Exercise], query: String) -> [Exercise] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return exercises
            .filter { $0.name.localizedStandardContains(trimmed) }
            .sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }

    /// The subtitle for a flat search hit: the "Parent › Name" breadcrumb (e.g. "Stretching › Legs"), the bare category name when it's already
    /// top-level, or `nil` when the exercise carries no category. After #349 subdivided the
    /// movement groups (Warm-Up, Mobility, Stretching, Rehab / Prehab) into the same muscle
    /// buckets the lifts use, a leaf name alone (e.g. "Legs") no longer identifies which group a
    /// search hit belongs to — the parent is what disambiguates it.
    public static func searchSubtitle(for exercise: Exercise) -> String? {
        guard let category = exercise.category else { return nil }
        return breadcrumb(for: category)
    }

    /// The "Parent › Name" (or bare name, for a top-level cluster) breadcrumb.
    private static func breadcrumb(for cluster: ExerciseCategory) -> String {
        cluster.parent.map { "\($0.name) › \(cluster.name)" } ?? cluster.name
    }

}
