import Foundation

/// Which rides are "the same unit" (issues #473, #474): rides of one library template, or —
/// for rides Claude wrote in watts — the same name and the same order of segment lengths.
public enum RideHistory {

    /// The grouping key of a ride day; nil for a strength day or a ride without a plan (a free
    /// ride is compared with nothing).
    nonisolated public static func key(templateId: String?, name: String, segmentSeconds: [Int]) -> String? {
        if let templateId, !templateId.isEmpty { return "template:\(templateId)" }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, !segmentSeconds.isEmpty else { return nil }
        return "plan:\(trimmed)|\(segmentSeconds.map(String.init).joined(separator: ","))"
    }

    public static func key(of day: TrainingDay) -> String? {
        guard day.isCycling, day.rideOrigin != .free else { return nil }
        return key(
            templateId: day.rideTemplateId, name: day.rideName,
            segmentSeconds: day.rideTemplateId == nil ? day.rideSegments.map(\.seconds) : []
        )
    }

    /// When a ride was ridden: its start, else its planned date.
    public static func riddenAt(_ day: TrainingDay) -> Date {
        day.rideResult?.startedAt ?? day.startedAt ?? day.date
    }

    /// True when `day` is part of the athlete's own training, not a coached athlete's (issue #579).
    /// A day whose block has no profile counts as own, as it did before coached athletes existed.
    public static func isOwnTraining(_ day: TrainingDay) -> Bool {
        !(day.cycle?.block?.profile?.isCoachedAthlete ?? false)
    }

    /// True when `day` and `other` belong to the same athlete: both the own training, or the same
    /// coached athlete.
    public static func sameAthlete(_ day: TrainingDay, _ other: TrainingDay) -> Bool {
        if isOwnTraining(day) { return isOwnTraining(other) }
        return other.cycle?.block?.profile?.id == day.cycle?.block?.profile?.id
    }

    /// The ridden days of `day`'s unit among `days`, oldest first, `day` included if ridden. Only
    /// rides of `day`'s athlete count (issue #579), never another profile's.
    public static func rides(sameAs day: TrainingDay, in days: [TrainingDay]) -> [TrainingDay] {
        guard let key = key(of: day) else { return [] }
        return days
            .filter { $0.status == .completed && $0.rideResult != nil && Self.key(of: $0) == key }
            .filter { sameAthlete(day, $0) }
            .sorted { riddenAt($0) < riddenAt($1) }
    }

    /// One month of rides for the list of all rides (issue #483).
    public struct Month: Identifiable {
        /// The first moment of the month.
        public let start: Date
        /// Newest first.
        public let days: [TrainingDay]
        public var id: Date { start }
    }

    /// The ridden rides among `days` by month, newest month and newest ride first (issue #483).
    public static func byMonth(_ days: [TrainingDay], calendar: Calendar = .current) -> [Month] {
        let ridden = days
            .filter { $0.isCycling && $0.status == .completed }
            .sorted { riddenAt($0) > riddenAt($1) }
        var months: [Month] = []
        for day in ridden {
            let start = calendar.dateInterval(of: .month, for: riddenAt(day))?.start ?? riddenAt(day)
            if let last = months.last, last.start == start {
                months[months.count - 1] = Month(start: start, days: last.days + [day])
            } else {
                months.append(Month(start: start, days: [day]))
            }
        }
        return months
    }

    /// The rides of the same unit ridden before `day`, oldest first.
    public static func earlierRides(than day: TrainingDay, in days: [TrainingDay]) -> [TrainingDay] {
        let start = riddenAt(day)
        return rides(sameAs: day, in: days).filter { $0.id != day.id && riddenAt($0) < start }
    }
}

extension RideAnalysis {
    /// The overview of a ridden day; nil before it has a result. The zones use the profile the
    /// ride started with; what it didn't have yet (say, an LTHR entered later, issue #631) comes
    /// from `profile`. `wholeRide` measures the work over the whole ride instead of the
    /// intervals, as an imported ride is (issue #627).
    @MainActor
    public static func summarize(_ day: TrainingDay, profile: PowerProfile?, wholeRide: Bool = false) -> Summary? {
        guard let result = day.rideResult else { return nil }
        return summarize(
            result: result, planned: wholeRide ? [] : day.effectiveRideSegments, samples: day.rideSamples,
            profile: day.rideScaling?.profile.map { $0.filled(from: profile) } ?? profile
        )
    }
}
