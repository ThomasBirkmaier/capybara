import Foundation

/// Issue #858: the history of a route. Rides on the same route (`ActivityComparisons.sameRoute`)
/// are found by measuring their recordings, which is too slow to repeat for a key, so a route's
/// history is keyed by the rides it holds: `route:<id>,<id>,…`, the IDs sorted so the same rides
/// make the same key.
extension RideHistory {

    private nonisolated static let routePrefix = "route:"

    /// The key of the history of the rides `rideIDs` on one route; nil for fewer than two rides,
    /// which have nothing to compare.
    nonisolated public static func routeKey(rideIDs: [UUID]) -> String? {
        let ids = Set(rideIDs)
        guard ids.count > 1 else { return nil }
        return routePrefix + ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    /// The rides a `routeKey` was made of; nil for any other key.
    nonisolated public static func rideIDs(ofRouteKey key: String) -> Set<UUID>? {
        guard key.hasPrefix(routePrefix) else { return nil }
        let ids = key.dropFirst(routePrefix.count).split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        return ids.isEmpty ? nil : Set(ids)
    }

    /// The rides of a route's history among `days` and `activities`: exactly the ridden own days
    /// and the imported rides whose IDs the key holds, each list oldest first.
    static func rides(
        ofRoute ids: Set<UUID>, days: [TrainingDay], activities: [ExternalActivity]
    ) -> (days: [TrainingDay], activities: [ExternalActivity]) {
        let trained = days
            .filter { ids.contains($0.id) && $0.status == .completed && $0.rideResult != nil && isOwnTraining($0) }
            .sorted { riddenAt($0) < riddenAt($1) }
        let imported = activities
            .filter { ids.contains($0.id) && $0.sport.isCycling }
            .sorted { $0.startDate < $1.startDate }
        return (trained, imported)
    }
}

extension RideTrend {
    /// The length of one step when two rides of a route are laid over each other by distance.
    nonisolated public static let distanceStepMeters = 100

    /// Issue #861: `values` (1 Hz) of a ride on a route per `distanceStepMeters` of the way, so two
    /// rides of the route lie over each other where they were on the road, not when: the mean of
    /// the seconds in each step, by `distance` (decimeters since the start, one per second). A
    /// second without a distance counts at the last distance before it; a step no value fell in is
    /// nil. Empty without any distance.
    nonisolated public static func distanceMeans(_ values: [Int?], distance: [Int?]) -> [Int?] {
        let stepDecimeters = distanceStepMeters * 10
        var sums: [Int] = []
        var counts: [Int] = []
        var lastDistance: Int?
        for second in values.indices {
            if distance.indices.contains(second), let meters = distance[second] { lastDistance = meters }
            guard let reached = lastDistance else { continue }
            let step = max(0, reached / stepDecimeters)
            if step >= sums.count {
                sums.append(contentsOf: repeatElement(0, count: step - sums.count + 1))
                counts.append(contentsOf: repeatElement(0, count: step - counts.count + 1))
            }
            guard let value = values[second] else { continue }
            sums[step] += value
            counts[step] += 1
        }
        return zip(sums, counts).map { sum, count in
            count > 0 ? Int((Double(sum) / Double(count)).rounded()) : nil
        }
    }
}
