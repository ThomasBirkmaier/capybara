import Foundation

/// The two lists of Progress › Exercises (issue #1026), picked with "Trained / All" above them.
nonisolated public enum ExerciseListScope: String, CaseIterable, Sendable {
    /// Every main lift and every exercise with logged history; the list opens on it.
    case trained
    /// The athlete's whole exercise library, filtered by the muscle-group chips.
    case all
}

/// Which exercises Progress › Exercises lists (issue #1026), the one list that replaced
/// "All exercises" there and the exercise library in Settings. A search always looks through the
/// whole library, so a search on "Trained" still finds an exercise that was never trained.
public enum ExerciseListing {

    /// Whether the list draws from the whole library: under "All", and for any search text.
    public static func listsLibrary(scope: ExerciseListScope, query: String) -> Bool {
        scope == .all || !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Whether `exercise` belongs to "Trained": a main lift, or one of `withHistory` (the ids of
    /// the exercises with logged history, `ExerciseHistory.hasHistory`).
    public static func isTrained(_ exercise: Exercise, withHistory: Set<UUID>) -> Bool {
        exercise.kind == .mainLift || withHistory.contains(exercise.id)
    }

    /// The listed exercises of `library`, by name. Without a search, "Trained" lists the trained
    /// ones and "All" every exercise; a search text finds its matches in the whole library. The
    /// muscle-group chip `group` filters only under "All", where the chips show, so a chip left
    /// picked there never hides a hit on "Trained".
    public static func listed(
        _ library: [Exercise], scope: ExerciseListScope, query: String,
        group: MuscleGroup?, withHistory: Set<UUID>
    ) -> [Exercise] {
        let chip = scope == .all ? group : nil
        if listsLibrary(scope: scope, query: query) {
            return ExercisePicking.filtered(library, query: query, group: chip)
        }
        let trained = library.filter { isTrained($0, withHistory: withHistory) }
        return ExercisePicking.filtered(trained, query: "", group: nil)
    }
}
