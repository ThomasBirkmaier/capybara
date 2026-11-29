import Foundation

/// Which exercises are eligible to be **promoted** to a main lift (issue #353) — i.e. to start
/// carrying its own 1RM under Progress → 1-rep maxes. `Exercise.kind` is the single switch (see
/// `ExerciseKind`); this engine only decides who is offered the switch, it never flips it.
nonisolated public enum OneRepMaxCandidates {

    /// Eligible = loaded (bodyweight/`.time` holds have no weight to track a max of) AND not
    /// already a main lift AND not a variation with a base already set (a variation derives its
    /// max via base × factor — promoting it would shadow that derivation, see `OneRepMax.effective`).
    /// Sorted case-insensitively by name, matching the 1RM list's own ordering.
    public static func promotable(from exercises: [Exercise]) -> [Exercise] {
        exercises
            .filter { $0.isLoaded && $0.kind != .mainLift && $0.oneRMBaseExerciseId == nil }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
