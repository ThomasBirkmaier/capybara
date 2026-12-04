import Foundation

/// The muscles a catalog exercise trains directly where the general rule of `MuscleSetCredit`
/// (the largest share, plus every share of at least 35 %) would pick wrongly (issue #862). The
/// squat family trains the quads and glutes, the deadlift family the glutes, hamstrings and lower
/// back, the Romanian and stiff-leg deadlifts the hamstrings and glutes; the lower back or core
/// share of a squat is stabilisation, not a hard set for that muscle. The column `direct` in
/// tools/catalog/systemic-load.md lists the resulting direct muscles of every entry.
extension ExerciseCatalog {

    /// Catalog slug → the muscles it trains directly. A muscle the exercise has no share in is
    /// ignored at use (`MuscleSetCredit.directMuscles`).
    nonisolated static let directMuscleOverrides: [String: Set<MuscleGroup>] = [
        "squat": [.glutes, .quads],
        "deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "squat-high-bar": [.glutes, .quads],
        "squat-front": [.glutes, .quads],
        "box-squat": [.glutes, .quads],
        "pause-squat": [.glutes, .quads],
        "safety-bar-squat": [.glutes, .quads],
        "zercher-squat": [.glutes, .quads],
        "pin-squat": [.glutes, .quads],
        "anderson-squat": [.glutes, .quads],
        "hack-squat": [.glutes, .quads],
        "belt-squat": [.glutes, .quads],
        "split-squat": [.glutes, .quads],
        "smith-machine-squat": [.glutes, .quads],
        "tempo-squat": [.glutes, .quads],
        "tempo-squat-2": [.glutes, .quads],
        "paused-squat-below-parallel": [.glutes, .quads],
        "paused-squat-at-parallel": [.glutes, .quads],
        "pin-squat-below-parallel": [.glutes, .quads],
        "pin-squat-at-parallel": [.glutes, .quads],
        "pin-squat-above-parallel": [.glutes, .quads],
        "banded-squat": [.glutes, .quads],
        "chain-squat": [.glutes, .quads],
        "reverse-band-squat": [.glutes, .quads],
        "1-5-rep-squat": [.glutes, .quads],
        "bottom-up-pin-squat": [.glutes, .quads],
        "tempo-front-squat": [.glutes, .quads],
        "tempo-front-squat-2": [.glutes, .quads],
        "cambered-bar-squat": [.glutes, .quads],
        "buffalo-bar-squat": [.glutes, .quads],
        "deadlift-sumo": [.glutes, .hamstrings, .lowerBackErectors],
        "deadlift-rdl": [.glutes, .hamstrings],
        "deadlift-deficit": [.glutes, .hamstrings, .lowerBackErectors],
        "trap-bar-deadlift": [.glutes, .quads],
        "stiff-leg-deadlift": [.glutes, .hamstrings],
        "snatch-grip-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "block-pull-rack-pull": [.glutes, .latsUpperBack, .lowerBackErectors],
        "pause-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "deficit-sumo-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "single-leg-romanian-deadlift": [.glutes, .hamstrings],
        "tempo-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "tempo-deadlift-2": [.glutes, .hamstrings, .lowerBackErectors],
        "paused-deadlift-below-knee": [.glutes, .hamstrings, .lowerBackErectors],
        "paused-deadlift-above-knee": [.glutes, .hamstrings, .lowerBackErectors],
        "pin-pull-below-knee": [.glutes, .hamstrings, .lowerBackErectors],
        "pin-pull-above-knee": [.glutes, .latsUpperBack, .lowerBackErectors],
        "pin-pull-mid-thigh-lockout": [.glutes, .lowerBackErectors, .trapsNeck],
        "banded-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "chain-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "reverse-band-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "speed-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "anderson-deadlift": [.glutes, .hamstrings, .lowerBackErectors],
        "hex-bar-deadlift-high-handle": [.glutes, .quads],
        "deadlift-against-bands": [.glutes, .hamstrings, .lowerBackErectors]
    ]

    /// The direct muscles the catalog sets for the exercise behind `catalogKey`, or nil when it
    /// isn't a built-in or the general rule applies.
    nonisolated public static func directMuscleOverride(catalogKey: String?) -> Set<MuscleGroup>? {
        guard let catalogKey, catalogKey.hasPrefix(catalogKeyPrefix) else { return nil }
        return directMuscleOverrides[String(catalogKey.dropFirst(catalogKeyPrefix.count))]
    }
}
