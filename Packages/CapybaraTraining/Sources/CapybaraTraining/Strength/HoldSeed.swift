import Foundation

/// The starting hold time of a `.time` exercise (issue #523): the athlete's last performed hold
/// of this exercise, else 30 s. Replaces the former global "Default hold time" setting.
extension Exercise {
    /// The hold an exercise without any performed hold starts from.
    public static let fallbackHoldSeconds: Double = 30

    /// The duration of the most recent performed hold of this exercise (a substitution counts for
    /// the exercise actually performed). Ordered by `completedAt`, else the day's date, then the
    /// set index, so legacy rows without a stamp resolve the same way on every launch. Holds of
    /// `excludingDay` don't count: inside a session, a short first set must not shrink the
    /// target of the sets after it. `nil` without a hold.
    public func lastHoldSeconds(excludingDay day: TrainingDay? = nil) -> Double? {
        let excludedID = day?.id
        let holds = effectiveHistorySlots
            .filter { excludedID == nil || $0.day?.id != excludedID }
            .flatMap { slot in
                slot.performedSets
                    .filter { ($0.durationSeconds ?? 0) > 0 }
                    .map { (date: $0.completedAt ?? slot.day?.date ?? .distantPast, set: $0) }
            }
        return holds
            .max { ($0.date, $0.set.setIndex) < ($1.date, $1.set.setIndex) }?
            .set.durationSeconds
    }

    /// `lastHoldSeconds()`, else `fallbackHoldSeconds` — the seed for a newly planned hold.
    public var holdSeedSeconds: Double { lastHoldSeconds() ?? Self.fallbackHoldSeconds }
}
