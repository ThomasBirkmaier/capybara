import Foundation
import SwiftData

/// A group in the exercise library (e.g. "Main Lifts" › "Squat", or "Accessories" › "Back").
/// Two-level tree via `parent`/`children`; owns its exercises with cascade delete.
@Model
public final class ExerciseCategory {
    public var id: UUID = UUID()
    public var name: String = ""
    /// Curated per-group color, set at catalog seed time (`ExerciseCatalog`). NOT currently
    /// rendered anywhere — the UI colors muscle groups through `MuscleGroup+UI`'s hardcoded
    /// per-case switch, entirely independently of this property. Reserved for future use.
    public var colorHex: String = "#378ADD"
    public var sortOrder: Int = 0

    public var profile: AthleteProfile?

    // Sub-category hierarchy.
    public var parent: ExerciseCategory?

    @Relationship(deleteRule: .cascade, inverse: \ExerciseCategory.parent)
    var children: [ExerciseCategory] = []

    // One-to-many: a category owns its exercises — cascade so deleting a category deletes them.
    @Relationship(deleteRule: .cascade, inverse: \Exercise.category)
    var exercises: [Exercise] = []

    public init() {}

    public var sortedChildren: [ExerciseCategory] {
        children.sorted { $0.sortOrder < $1.sortOrder }
    }

    public var sortedExercises: [Exercise] {
        exercises.sorted { $0.sortOrder < $1.sortOrder }
    }
}
