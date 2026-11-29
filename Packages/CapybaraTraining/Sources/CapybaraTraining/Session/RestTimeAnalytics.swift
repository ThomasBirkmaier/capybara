import Foundation

/// Pure "time between sets" analytics (issue #269) — a truthful label for what this actually
/// measures: completion-to-completion gaps across a day's performed sets, attributed
/// flat-chronologically across every exercise (no superset grouping — deferred, see draft #273),
/// NOT pure rest. Excludes any gap that spans a pause (the athlete stepping away from the app,
/// not resting between sets — see `ActiveWorkoutState.closedPauseIntervals(at:)`).
///
/// Input contract: callers pass `completedAt` stamps of PERFORMED sets only (`!isSkipped`) — an
/// unperformed/skipped set was never actually done, so it has nothing to say about rest.
nonisolated public enum RestTimeAnalytics {

    /// Aggregate over `gaps(completions:pauses:)` — nil when there are no included gaps (fewer
    /// than two stamps, or every gap excluded by a pause).
    public struct Summary: Equatable, Sendable {
        public let averageSeconds: Double
        public let sampleCount: Int

        public init(averageSeconds: Double, sampleCount: Int) {
            self.averageSeconds = averageSeconds
            self.sampleCount = sampleCount
        }
    }

    /// Successive completion-to-completion gaps. `completions` need not already be ordered — it
    /// is sorted ascending first. A gap is dropped when its OPEN interval — strictly between the
    /// two stamps — intersects a pause span: a pause that merely touches a gap's boundary (ends
    /// exactly at the earlier stamp, or starts exactly at the later one) does NOT exclude it —
    /// only a pause that actually falls between two completions does.
    public static func gaps(completions: [Date], pauses: [DateInterval]) -> [TimeInterval] {
        let ordered = completions.sorted()
        guard ordered.count >= 2 else { return [] }
        var result: [TimeInterval] = []
        for index in 1..<ordered.count {
            let start = ordered[index - 1]
            let end = ordered[index]
            let spansPause = pauses.contains { pause in pause.start < end && pause.end > start }
            guard !spansPause else { continue }
            result.append(end.timeIntervalSince(start))
        }
        return result
    }

    /// `nil` when `gaps(completions:pauses:)` yields nothing to average (fewer than two stamps,
    /// or every gap excluded by a pause).
    public static func summary(completions: [Date], pauses: [DateInterval]) -> Summary? {
        let included = gaps(completions: completions, pauses: pauses)
        guard !included.isEmpty else { return nil }
        let total = included.reduce(0, +)
        return Summary(averageSeconds: total / Double(included.count), sampleCount: included.count)
    }
}
