import Foundation
import SwiftData

extension ExerciseLibrary {
    /// Issue #899: deletes an exercise from the library. Past blocks keep showing it by name: its
    /// name goes onto every plan and log row that names it (the relationship nullifies on delete,
    /// `PlannedExercise.displayName` falls back to the stored name), and its own 1RM entries leave
    /// the athlete's 1RM history. Nothing is deleted when the rows can't be read (review L25), so
    /// no past block loses the name. Returns whether the exercise was deleted.
    @discardableResult
    public static func delete(_ exercise: Exercise, context: ModelContext) -> Bool {
        guard let planned = try? context.fetch(FetchDescriptor<PlannedExercise>()),
              let snapshots = try? context.fetch(FetchDescriptor<StrengthSnapshot>())
        else { return false }
        for slot in planned
        where slot.exercise?.id == exercise.id || slot.loggedExercise?.id == exercise.id {
            if slot.exerciseNameSnapshot.isEmpty, let name = slot.effectiveExercise?.name {
                slot.exerciseNameSnapshot = name
            }
        }
        // Ids are unique, so the entry goes from every snapshot that holds it, whoever's it is.
        OneRepMax.removeExercise(exercise.id, snapshots: snapshots, context: context)
        context.delete(exercise)
        context.saveChanges()
        return true
    }
}
