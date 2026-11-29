import Foundation

/// Whether a set carries external load (kg) or is bodyweight/resistance-only. String-backed;
/// stored on `Exercise.loadModeRaw`, read through `Exercise.load`. `loaded` is the sole
/// tonnage-bearing case (see `Exercise.isLoaded`); `bodyweightPlus` (issue #430) is bodyweight
/// work that may carry an optional added weight (belt, vest, dumbbell) which is recorded and
/// displayed ("+10 kg") but never counts toward tonnage, muscle distribution or 1RM.
/// Orthogonal to `SetTarget`.
nonisolated public enum SetLoad: String, CaseIterable, Codable, Sendable {
    case loaded
    case bodyweight
    case bodyweightPlus

    /// Default load for a kind absent an override: main lifts/variations/accessories are loaded,
    /// warm-up/mobility/stretch/rehab are bodyweight.
    public static func `default`(for kind: ExerciseKind) -> SetLoad {
        switch kind {
        case .mainLift, .variation, .accessory: return .loaded
        case .warmUp, .mobility, .stretch, .rehab: return .bodyweight
        }
    }

    /// Whether a set of this load records a weight value at all — `loaded` (the barbell load) and
    /// `bodyweightPlus` (the optional added weight); plain `bodyweight` has no weight cell.
    public var recordsWeight: Bool { self != .bodyweight }

    /// True only for `bodyweightPlus`: the recorded weight is an optional *added* weight, shown
    /// with a "+" prefix, where 0 means "bodyweight only".
    public var isAddedWeight: Bool { self == .bodyweightPlus }
}
