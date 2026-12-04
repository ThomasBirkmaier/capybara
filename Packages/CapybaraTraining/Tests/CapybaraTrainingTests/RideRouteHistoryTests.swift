import Foundation
import SwiftData
import Testing
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Issue #858: the rides on one route open a history of their own, where two can be compared.
@MainActor
@Suite("RideRouteHistory")
struct RideRouteHistoryTests {
    private let start = Date(timeIntervalSince1970: 1_748_757_600)

    private func activity(_ name: String, daysLater: Double, in context: ModelContext) -> ExternalActivity {
        let activity = ExternalActivity()
        activity.name = name
        activity.sport = .ride
        activity.elapsedSeconds = 11_000
        activity.movingSeconds = 10_800
        activity.startDate = start.addingTimeInterval(daysLater * 86_400)
        context.insert(activity)
        return activity
    }

    @Test("A route's history holds exactly its rides, oldest first, and none of the same name elsewhere")
    func sr_29221ce3_ak_c31r_routeHistoryHoldsItsRides() throws {
        let container = try TestSchema.makeContainer()
        let context = container.mainContext
        let current = activity("75 km Happing", daysLater: 30, in: context)
        let oldest = activity("75 km Happing", daysLater: 1, in: context)
        let middle = activity("Evening loop", daysLater: 10, in: context)
        // Same name, but on another route: not part of this history.
        _ = activity("75 km Happing", daysLater: 20, in: context)
        let day = TrainingDay()
        context.insert(day)
        day.sessionType = .cycling
        day.status = .completed
        day.rideName = "75 km Happing"
        day.rideResult = RideResult(
            source: .trainer, startedAt: start.addingTimeInterval(5 * 86_400),
            finishedAt: start.addingTimeInterval(5 * 86_400 + 10_800), durationSeconds: 10_800
        )

        // The order the rides come in doesn't change the key.
        let key = try #require(RideHistory.routeKey(rideIDs: [current.id, middle.id, oldest.id]))
        #expect(RideHistory.routeKey(rideIDs: [oldest.id, current.id, middle.id]) == key)
        #expect(RideHistory.rideIDs(ofRouteKey: key) == [current.id, middle.id, oldest.id])

        let days = try context.fetch(FetchDescriptor<TrainingDay>())
        let activities = try context.fetch(FetchDescriptor<ExternalActivity>())
        let rides = RideHistory.rides(ofKey: key, days: days, activities: activities)
        #expect(rides.activities.map(\.id) == [oldest.id, middle.id, current.id])
        #expect(rides.days.isEmpty)
    }

    @Test("A ride alone on its route has no history of the route")
    func sr_29221ce3_ak_rybf_aloneOnItsRoute() {
        let id = UUID()
        #expect(RideHistory.routeKey(rideIDs: []) == nil)
        #expect(RideHistory.routeKey(rideIDs: [id]) == nil)
        #expect(RideHistory.routeKey(rideIDs: [id, id]) == nil)
        #expect(RideHistory.rideIDs(ofRouteKey: "workout:the cure|1800") == nil)
        #expect(RideHistory.rideIDs(ofRouteKey: "route:") == nil)
    }

    @Test("Two rides of a route lie over each other by distance, in 100 m steps")
    func sr_29221ce3_ak_j0kp_distanceMeans() {
        // 0, 50, 100, 150, 200, 250 m (decimeters); the fourth second has no distance.
        let distance: [Int?] = [0, 500, 1_000, nil, 2_000, 2_500]
        let power: [Int?] = [100, 200, 300, 500, nil, nil]
        // Step 0: 100 and 200; step 1: 300 and 500 (counted at 100 m); step 2: no power.
        #expect(RideTrend.distanceMeans(power, distance: distance) == [150, 400, nil])
        // Slower on the same road: the steps stay where they are on the road.
        let slow: [Int?] = [0, 250, 500, 750, 1_000, 1_250, 1_500, 1_750]
        #expect(RideTrend.distanceMeans([200, 200, 200, 200, 300, 300, 300, 300], distance: slow) == [200, 300])
        #expect(RideTrend.distanceMeans([100, 100], distance: [nil, nil]).isEmpty)
    }
}
