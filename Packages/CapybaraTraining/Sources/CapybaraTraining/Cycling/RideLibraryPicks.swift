import Foundation

/// Issue #1094: the Ride tab shows the library rides the athlete rides most, not the first three
/// of the alphabet. Search, category chips and sort sit on the whole library behind "All".
///
/// A template's rides are counted like its history ("All rides of this session"): every ridden
/// ride with the template's unit key (`RideHistory.key(of:custom:)`), so a ride of an older
/// version with other segment lengths counts for that version, not this one.
nonisolated public enum RideLibraryPicks {

    /// How many library rides the Ride tab shows.
    public static let count = 3

    /// How often one unit was ridden, and when last.
    public struct Usage: Equatable, Sendable {
        public var rides: Int
        public var lastRide: Date

        public init(rides: Int, lastRide: Date) {
            self.rides = rides
            self.lastRide = lastRide
        }
    }

    /// The usage per unit key of the ridden rides in `rides` (unit key and when it was ridden).
    /// A ride without a key (a free ride, an unknown structure) counts for none.
    public static func usage(_ rides: [(key: String?, riddenAt: Date)]) -> [String: Usage] {
        var usage: [String: Usage] = [:]
        for ride in rides {
            guard let key = ride.key else { continue }
            if let known = usage[key] {
                usage[key] = Usage(rides: known.rides + 1, lastRide: max(known.lastRide, ride.riddenAt))
            } else {
                usage[key] = Usage(rides: 1, lastRide: ride.riddenAt)
            }
        }
        return usage
    }

    /// The `limit` templates of `templates` ridden most often by `usage` (per unit key, with
    /// `custom` the athlete's own templates for the lineage): more rides first, then the one
    /// ridden last, then by name. Two templates of one unit count once, by the first of them.
    /// While fewer than `limit` were ridden, the rest follow by name
    /// (`RideLibrarySort.alphabetical`), so a new athlete still sees `limit` rides.
    public static func mostRidden(
        _ templates: [RideTemplate], custom: [RideTemplate], usage: [String: Usage], limit: Int = count
    ) -> [RideTemplate] {
        let alphabetical = RideLibrarySort.alphabetical.sorted(templates)
        var seenKeys: Set<String> = []
        var ridden: [(template: RideTemplate, usage: Usage)] = []
        for template in alphabetical {
            guard let key = RideHistory.key(of: template, custom: custom), let used = usage[key],
                  used.rides > 0, seenKeys.insert(key).inserted else { continue }
            ridden.append((template, used))
        }
        // Equal rides and dates keep the alphabetical order they came in.
        let ranked = ridden.enumerated().sorted { lhs, rhs in
            let left = lhs.element.usage
            let right = rhs.element.usage
            if left.rides != right.rides { return left.rides > right.rides }
            if left.lastRide != right.lastRide { return left.lastRide > right.lastRide }
            return lhs.offset < rhs.offset
        }
        .map(\.element.template)
        let picked = Array(ranked.prefix(max(0, limit)))
        let pickedIDs = Set(picked.map(\.id))
        let filler = alphabetical.filter { !pickedIDs.contains($0.id) }
        return picked + filler.prefix(max(0, limit - picked.count))
    }
}

extension RideLibraryPicks {
    /// The usage of the athlete's own ridden rides among `days`: finished rides with a result,
    /// of the own training (`RideHistory.isOwnTraining`), by their unit key.
    @MainActor
    public static func usage(days: [TrainingDay]) -> [String: Usage] {
        usage(days.compactMap { day -> (key: String?, riddenAt: Date)? in
            guard day.isCycling, day.status == .completed, day.rideResult != nil,
                  RideHistory.isOwnTraining(day) else { return nil }
            return (key: RideHistory.key(of: day), riddenAt: RideHistory.riddenAt(day))
        })
    }
}
