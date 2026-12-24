import Foundation

/// Whether a first-launch seed may run, given a count that may be UNKNOWN (nil = the fetch
/// threw). Fails closed: a skipped seed self-heals on the next launch, a wrong seed pollutes
/// real athlete data. Only a confirmed zero seeds.
nonisolated public enum FirstLaunchSeedGate {
    public static func shouldSeed(existingCount: Int?) -> Bool {
        existingCount == 0
    }

    /// The `UserDefaults` key that says the starter block (issue #261) was laid out once, or that
    /// the store already held a block when it was first looked at.
    public static let starterBlockSeededKey = "starterBlockSeeded"

    /// Whether the starter block may be laid out: once in an install's life, on a confirmed empty
    /// store. The count alone let it come back at the next launch after the athlete deleted it
    /// to begin with their own (review 28).
    public static func shouldSeedStarterBlock(existingCount: Int?, seededBefore: Bool) -> Bool {
        !seededBefore && shouldSeed(existingCount: existingCount)
    }

    /// Whether the starter block counts as laid out from now on: after its seed, and for a store
    /// that already holds a block (an install from before the flag, or a restored backup).
    public static func marksStarterBlockSeeded(existingCount: Int?, seeded: Bool) -> Bool {
        seeded || (existingCount ?? 0) > 0
    }
}
