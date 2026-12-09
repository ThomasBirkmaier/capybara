import Foundation
import Testing
@testable import CapybaraTraining

/// Review L26: positions are stored as the difference to the one before, which across the 180th
/// meridian (179.9° to −179.9°) is beyond 32 bits. It used to be clamped, shifting every later
/// position by 145°.
@Suite("Activity series across the 180th meridian")
struct ActivitySeriesMeridianTests {

    @Test("A ride across the 180th meridian reads back every position exactly")
    func sr_315f414f_ak_j1xv_meridianRoundTrip() throws {
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let longitudes = [179.8, 179.9, -179.9, -179.8, 179.95, -180, 180]
        let points = longitudes.enumerated().map { index, longitude in
            ActivityPoint(time: start.addingTimeInterval(Double(index)), latitude: 65.5, longitude: longitude)
        }
        let series = ActivitySeries(points: points, start: start)
        let read = try #require(ActivitySeries(data: try series.encoded()))
        #expect(read == series)
        #expect(read.longitude == [1_798_000_000, 1_799_000_000, -1_799_000_000, -1_798_000_000,
                                   1_799_500_000, -1_800_000_000, 1_800_000_000])
        #expect(read.latitude.allSatisfy { $0 == 655_000_000 })
    }
}
