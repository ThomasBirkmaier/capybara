import Foundation

/// Issue #1116 (review F5): a planned ride ridden outside is ticked off with "Log ride" (an
/// import never touches the plan, #592), and the bike computer's recording of it is imported
/// too. The log has no recording and its time is only the day the athlete gave it, so the two
/// never overlap. The rule for one ride: a ride logged by hand without a recording and an
/// imported ride on the same calendar day with a similar length (`ActivityImport.isSimilarDuration`)
/// are the same ride, one log for at most one import. The import's duplicate check, "Log ride"
/// and the training load all use it, in either order.
nonisolated public enum HandLoggedRide {

    /// Whether `known`, an activity the app holds, and an activity of `sport` that started at
    /// `start` and lasted `seconds` are one ride by this rule.
    public static func isSame(
        _ known: KnownActivity, start: Date, seconds: Double?, sport: ActivitySport,
        calendar: Calendar = .current
    ) -> Bool {
        known.isHandLoggedRide && sport.isCycling
            && calendar.isDate(known.start, inSameDayAs: start)
            && ActivityImport.isSimilarDuration(seconds, known.durationSeconds)
    }

    /// The imported ride of `imported` that a ride logged by hand on `day` for `duration` is:
    /// a cycling activity on that day with a similar length, the nearest in length first; nil
    /// when there is none.
    public static func matching(
        day: Date, duration: TimeInterval, in imported: [KnownActivity], calendar: Calendar = .current
    ) -> KnownActivity? {
        imported
            .filter { activity in
                activity.activityID != nil && activity.sport?.isCycling == true
                    && calendar.isDate(activity.start, inSameDayAs: day)
                    && ActivityImport.isSimilarDuration(activity.durationSeconds, duration)
            }
            .min { abs(($0.durationSeconds ?? 0) - duration) < abs(($1.durationSeconds ?? 0) - duration) }
    }

    /// A ride logged by hand: its start and length.
    public struct Log: Equatable, Sendable {
        public var id: UUID
        public var start: Date
        public var seconds: Double

        public init(id: UUID, start: Date, seconds: Double) {
            self.id = id
            self.start = start
            self.seconds = seconds
        }
    }

    /// An imported ride: its start, length and sport.
    public struct Import: Equatable, Sendable {
        public var id: UUID
        public var start: Date
        public var seconds: Double
        public var sport: ActivitySport

        public init(id: UUID, start: Date, seconds: Double, sport: ActivitySport) {
            self.id = id
            self.start = start
            self.seconds = seconds
            self.sport = sport
        }
    }

    /// The logs of `logs` that an import of `imports` already counts, each import for at most one
    /// log: per log, oldest first, the free import of its day nearest in length.
    public static func coveredLogs(
        _ logs: [Log], imports: [Import], calendar: Calendar = .current
    ) -> Set<UUID> {
        var free = imports.filter(\.sport.isCycling)
        var covered: Set<UUID> = []
        for log in logs.sorted(by: { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }) {
            let candidates = free.indices.filter { index in
                calendar.isDate(free[index].start, inSameDayAs: log.start)
                    && ActivityImport.isSimilarDuration(free[index].seconds, log.seconds)
            }
            guard let best = candidates.min(by: {
                abs(free[$0].seconds - log.seconds) < abs(free[$1].seconds - log.seconds)
            }) else { continue }
            covered.insert(log.id)
            free.remove(at: best)
        }
        return covered
    }
}

extension TrainingDay {
    /// Issue #1116: a ride ticked off by hand: ridden, its result logged without a recording.
    public var isHandLoggedRide: Bool {
        guard isCycling, status == .completed, rideSamplesData == nil, let result = rideResult else { return false }
        return result.source == .manual && result.segments.isEmpty
    }
}
