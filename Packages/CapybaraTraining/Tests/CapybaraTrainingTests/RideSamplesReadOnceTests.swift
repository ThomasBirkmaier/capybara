import Testing
import Foundation
import SwiftData
@testable import CapybaraTraining
import CapybaraTrainingTestSupport

/// Code review E6: the load, time and curve caches and the export read a ride's recording once and
/// keep only their result, so a pass over every ride must not leave each recording decoded on its
/// day (0.28 MB per hour ridden, +113 MB for 410 rides).
@Suite("Ride recording read once")
@MainActor
struct RideSamplesReadOnceTests {

    private func ridden(in container: ModelContainer, seconds: Int = 120) -> TrainingDay {
        var samples = RideSamples()
        for second in 0..<seconds {
            samples.record(
                second: second, power: RideLiveReadings.Value(value: 200, source: .pedals),
                cadence: nil, heartRate: nil, erg: true
            )
        }
        let day = TrainingDay()
        container.mainContext.insert(day)
        day.rideSamples = samples
        return day
    }

    @Test("A pass over a ride decodes its recording without keeping it")
    func sr_1b8c5edc_ak_c5fz_rideReadOnceKeepsNothing() throws {
        let container = try TestSchema.makeContainer()
        let day = ridden(in: container)
        let samples = try #require(day.rideSamplesReadOnce)
        #expect(samples.count == 120)
        _ = RideCurveCache.curve(of: day)
        _ = RideFigureCache.figures(of: day)
        #expect(day.rideSamplesCache.decodeCount == 0)
        #expect(day.rideSamplesCache.value == nil)
    }

    @Test("A recording a screen already holds is taken from the memo, not decoded again")
    func sr_1b8c5edc_ak_c5fz_rideReadOnceUsesTheMemo() throws {
        let container = try TestSchema.makeContainer()
        let day = ridden(in: container)
        let held = try #require(day.rideSamples)
        #expect(day.rideSamplesCache.decodeCount == 1)
        #expect(day.rideSamplesReadOnce == held)
        #expect(day.rideSamplesCache.decodeCount == 1)
    }
}
