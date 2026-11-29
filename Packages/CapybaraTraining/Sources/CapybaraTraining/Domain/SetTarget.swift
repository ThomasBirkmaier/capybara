import Foundation

/// What a set counts: a rep count or a held duration. String-backed like every persisted domain
/// enum; stored on `Exercise.measurementTargetRaw`, read through `Exercise.target`. Orthogonal to
/// `SetLoad` — together they replace the former conflated `SetMeasurement`.
nonisolated public enum SetTarget: String, CaseIterable, Codable, Sendable {
    case reps
    case time

    /// Default target for a kind absent an override: stretch is held for time, everything else
    /// counts reps.
    public static func `default`(for kind: ExerciseKind) -> SetTarget {
        switch kind {
        case .stretch: return .time
        case .mainLift, .variation, .accessory, .warmUp, .mobility, .rehab: return .reps
        }
    }

    /// Whether a set row's plan/editor UI should show a standalone Reps column (issue #310).
    /// Weight-recording `.reps` work (loaded, or bodyweight + weight — issue #430) needs its own
    /// reps cell (the target column is weight); plain bodyweight `.reps` work has reps AS the
    /// target column already; `.time`-targeted work — whatever its load — has no reps concept at
    /// all, the athlete holds for a duration instead.
    public static func showsRepsColumn(load: SetLoad, target: SetTarget) -> Bool {
        load.recordsWeight && target != .time
    }

    /// Whether a slot's manual hold-time target needs seeding from the global default (issue
    /// #310) — true only when the (possibly newly assigned) exercise is `.time`-targeted AND the
    /// slot doesn't already carry a usable hold (nil or 0). Used by both the initial add and
    /// substitution so a `.time`→`.time` swap never stomps an athlete-tuned duration.
    public static func needsHoldSeed(currentDuration: Double?, target: SetTarget) -> Bool {
        target == .time && (currentDuration ?? 0) <= 0
    }

    /// Whether a slot's planned rep count needs seeding with a sensible default (issue #337) —
    /// symmetric with `needsHoldSeed`: true only when the (possibly newly assigned) exercise is
    /// `.reps`-targeted AND the slot doesn't already carry a usable rep count (`plannedReps`'s
    /// model default is `0`, so "nothing usable yet" is exactly `<= 0`, mirroring the hold seed's
    /// own "nil or 0" reading). Used by both the initial add and substitution so a `.reps` →
    /// `.reps` swap never stomps an athlete-tuned rep count.
    public static func needsRepsSeed(currentReps: Int, target: SetTarget) -> Bool {
        target == .reps && currentReps <= 0
    }
}
