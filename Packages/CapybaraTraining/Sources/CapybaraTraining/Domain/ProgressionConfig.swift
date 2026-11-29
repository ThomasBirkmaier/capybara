import Foundation

/// Per-iteration deltas applied by `ProgressionGenerator` when a cycle is materialized into
/// concrete training days. Codable value type serialized into `TrainingCycle.progressionData`.
///
/// The delta scales with the *iteration index* (0-based): iteration 0 is the base targets,
/// iteration 1 adds one delta, iteration 2 adds two, and so on. Which field is honoured depends
/// on the cycle's `ProgressionType`:
///   - `.moreWeight` → main lifts use `rirDelta` (negative = lower RIR = higher target RPE =
///     heavier, since the suggested weight is derived live from 1RM + RPE); accessory lifts use
///     `weightDeltaAbsolute` (kg added to the manual planned weight).
///   - `.moreSets`   → `setsDelta`
///   - `.moreReps`   → `repsDelta`
///
/// All fields default to zero, so an absent/garbage blob decodes to "no progression".
nonisolated public struct ProgressionConfig: Codable, Sendable, Equatable {
    /// kg added to a non-main-lift's manual planned weight per iteration.
    public var weightDeltaAbsolute: Double = 0
    /// Change in reps-in-reserve per iteration for main lifts. RIR = 10 − RPE, so a negative
    /// `rirDelta` *raises* the target RPE (heavier) each iteration.
    public var rirDelta: Double = 0
    /// Added to planned sets per iteration.
    public var setsDelta: Int = 0
    /// Added to planned reps per iteration.
    public var repsDelta: Int = 0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case weightDeltaAbsolute, rirDelta, setsDelta, repsDelta
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        weightDeltaAbsolute = try container.decodeIfPresent(Double.self, forKey: .weightDeltaAbsolute) ?? 0
        rirDelta            = try container.decodeIfPresent(Double.self, forKey: .rirDelta) ?? 0
        setsDelta           = try container.decodeIfPresent(Int.self, forKey: .setsDelta) ?? 0
        repsDelta           = try container.decodeIfPresent(Int.self, forKey: .repsDelta) ?? 0
    }
}
