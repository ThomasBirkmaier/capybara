import Foundation

/// Whether a first-launch seed may run, given a count that may be UNKNOWN (nil = the fetch
/// threw). Fails closed: a skipped seed self-heals on the next launch, a wrong seed pollutes
/// real athlete data. Only a confirmed zero seeds.
nonisolated public enum FirstLaunchSeedGate {
    public static func shouldSeed(existingCount: Int?) -> Bool {
        existingCount == 0
    }
}
