import Foundation

/// One library category: an owning cluster (or the ungrouped "Other" bucket) with its exercises,
/// breadcrumb title, and the tree-ordering keys of its cluster. Shared by the settings library
/// and the exercise picker so both group, sort and present exercises identically.
public struct ExerciseLibraryCategory: Identifiable {
    public let id: String
    public let categoryID: UUID?
    public let title: String
    /// The category's own name, without the parent breadcrumb (e.g. "Squat Variations" where
    /// `title` is "Lifts › Squat Variations"). Used for sub-group rows nested under a top-level
    /// parent, where the parent is already implied by the screen the row appears on.
    public let leafTitle: String
    public let topOrder: Int
    public let ownOrder: Int
    /// The category's exercises, ordered like the catalog seed (`sortOrder`, then name).
    public let exercises: [Exercise]
    /// The top-level cluster's id when this category nests under a parent (e.g. "Lifts");
    /// `nil` for a category that is already top-level (or the "Other" bucket).
    public let parentID: UUID?
    /// The top-level cluster's name when this category nests under a parent; `nil` otherwise.
    public let parentTitle: String?

    public var count: Int { exercises.count }
}

/// One top-level library row. A parent entry (e.g. "Lifts") carries its nested sub-groups and
/// drills into them; a leaf entry (e.g. "Warm-Up") carries no sub-groups and drills straight into
/// its exercises. Shared by the settings library and the exercise picker.
public struct ExerciseLibraryTopLevel: Identifiable {
    public let id: String
    /// The owning cluster's id (or the leaf's own id for a category with no parent); `nil` for
    /// the "Other" bucket.
    public let categoryID: UUID?
    public let title: String
    public let count: Int
    /// The nested sub-groups, sorted by their own order; empty for a leaf/movement entry.
    public let subgroups: [ExerciseLibraryCategory]
    /// The category's own exercises, ordered like the catalog seed; empty for a parent entry
    /// (its exercises live one level down, under `subgroups`).
    public let exercises: [Exercise]

    public var hasSubgroups: Bool { !subgroups.isEmpty }
}

/// The single grouping/sorting/search logic behind the exercise library and the exercise picker.
public enum ExerciseLibraryGrouping {

    /// Folds the flat `categories(from:)` leaves into top-level rows: a leaf with a `parentID`
    /// (e.g. "Squat Variations" under "Lifts") is nested under a synthesized parent entry keyed
    /// by that id; a leaf without a parent (a movement group, or "Other") becomes its own
    /// top-level entry with no sub-groups. Top-level rows are ordered by `topOrder` (shared by a
    /// parent and all of its children, and equal to a leaf's own `topOrder` when it has no
    /// parent); sub-groups are ordered by `ownOrder`.
    public static func topLevel(from exercises: [Exercise]) -> [ExerciseLibraryTopLevel] {
        let leaves = categories(from: exercises)
        var subgroupsByParent: [UUID: [ExerciseLibraryCategory]] = [:]
        for leaf in leaves {
            guard let parentID = leaf.parentID else { continue }
            subgroupsByParent[parentID, default: []].append(leaf)
        }

        var entries: [(topOrder: Int, entry: ExerciseLibraryTopLevel)] = []
        for (parentID, subgroups) in subgroupsByParent {
            let sorted = subgroups.sorted { $0.ownOrder < $1.ownOrder }
            entries.append((
                topOrder: subgroups[0].topOrder,
                entry: ExerciseLibraryTopLevel(
                    id: parentID.uuidString, categoryID: parentID,
                    title: subgroups[0].parentTitle ?? "",
                    count: sorted.reduce(0) { $0 + $1.count }, subgroups: sorted, exercises: []
                )
            ))
        }
        for leaf in leaves where leaf.parentID == nil {
            entries.append((
                topOrder: leaf.topOrder,
                entry: ExerciseLibraryTopLevel(
                    id: leaf.id, categoryID: leaf.categoryID, title: leaf.title,
                    count: leaf.count, subgroups: [], exercises: leaf.exercises
                )
            ))
        }
        return entries.sorted { $0.topOrder < $1.topOrder }.map(\.entry)
    }

    /// Groups `exercises` by their owning cluster into ordered, breadcrumb-titled categories
    /// (sub-groups show "Parent › Name"); unclustered exercises fall into a trailing "Other"
    /// category. Categories follow the cluster tree (top-level category, then sub-group); each
    /// category's exercises follow the catalog seed order (`sortOrder`, then name).
    public static func categories(from exercises: [Exercise]) -> [ExerciseLibraryCategory] {
        let grouped = Dictionary(grouping: exercises) { $0.category?.id }
        var result: [ExerciseLibraryCategory] = []
        for (_, items) in grouped {
            let sorted = items.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
            if let cluster = items.first?.category {
                let parent = cluster.parent
                let title = breadcrumb(for: cluster)
                result.append(ExerciseLibraryCategory(
                    id: cluster.id.uuidString, categoryID: cluster.id, title: title,
                    leafTitle: cluster.name,
                    topOrder: topLevelCluster(cluster).sortOrder, ownOrder: cluster.sortOrder,
                    exercises: sorted, parentID: parent?.id, parentTitle: parent?.name
                ))
            } else {
                // "Other" is a plain, non-localized fallback (issue #321: the package carries no
                // localization resources) — never shown as-is. The bucket is identified by
                // `categoryID == nil`, and the shell (`ExerciseLibraryCategory+UI`) substitutes
                // its own localized label at every display site.
                result.append(ExerciseLibraryCategory(
                    id: "ungrouped", categoryID: nil, title: "Other",
                    leafTitle: "Other",
                    topOrder: .max, ownOrder: 0, exercises: sorted, parentID: nil, parentTitle: nil
                ))
            }
        }
        return result.sorted { ($0.topOrder, $0.ownOrder) < ($1.topOrder, $1.ownOrder) }
    }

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

    /// The subtitle for a flat search hit: the same "Parent › Name" breadcrumb `categories(from:)`
    /// builds for browse rows (e.g. "Stretching › Legs"), the bare category name when it's already
    /// top-level, or `nil` when the exercise carries no category. After #349 subdivided the
    /// movement groups (Warm-Up, Mobility, Stretching, Rehab / Prehab) into the same muscle
    /// buckets the lifts use, a leaf name alone (e.g. "Legs") no longer identifies which group a
    /// search hit belongs to — the parent is what disambiguates it.
    public static func searchSubtitle(for exercise: Exercise) -> String? {
        guard let category = exercise.category else { return nil }
        return breadcrumb(for: category)
    }

    /// The shared "Parent › Name" (or bare name, for a top-level cluster) breadcrumb composition,
    /// used by both `categories(from:)` and `searchSubtitle(for:)` so the two can never drift.
    private static func breadcrumb(for cluster: ExerciseCategory) -> String {
        cluster.parent.map { "\($0.name) › \(cluster.name)" } ?? cluster.name
    }

    private static func topLevelCluster(_ cluster: ExerciseCategory) -> ExerciseCategory {
        var current = cluster
        while let parent = current.parent { current = parent }
        return current
    }
}
