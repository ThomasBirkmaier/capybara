import Testing
import Foundation
@testable import CapybaraTraining

/// The five-minute graph of the ride metric cards (issue #466).
@Suite("RideMetricHistory")
struct RideMetricHistoryTests {

    @Test("Always 60 points; before the ride's start they are empty")
    func sr_e5b2ef5e_ak_qztz_shortRideHasLeadingGaps() {
        let values: [Int?] = Array(repeating: 200, count: 12)
        let points = RideMetricHistory.points(values, endingAt: 12)
        #expect(points.count == 60)
        #expect(points.prefix(57).allSatisfy { $0 == nil })
        #expect(points[57] == 200) // seconds 0–1 (partial bucket at the start)
        #expect(points[58] == 200)
        #expect(points[59] == 200)
    }

    @Test("Each point is the mean of its 5-second bucket, and gaps are skipped")
    func sr_e5b2ef5e_ak_qztz_bucketMeans() {
        var values: [Int?] = Array(repeating: 100, count: 300)
        values[295] = 200
        values[296] = nil
        values[297] = 300
        values[298] = nil
        values[299] = nil
        let points = RideMetricHistory.points(values, endingAt: 300)
        #expect(points.first == 100)
        #expect(points.last == 250)
        values[295] = nil
        values[297] = nil
        #expect(RideMetricHistory.points(values, endingAt: 300).last == .some(nil))
    }

    @Test("The window follows the end second, and seconds not yet recorded are empty")
    func sr_e5b2ef5e_ak_qztz_windowFollowsTheEnd() {
        let values: [Int?] = (0..<600).map { $0 < 300 ? 100 : 200 }
        let points = RideMetricHistory.points(values, endingAt: 600)
        #expect(points.allSatisfy { $0 == 200 })
        let ahead = RideMetricHistory.points(values, endingAt: 610)
        #expect(ahead.last == .some(nil))
        #expect(ahead[57] == 200)
    }

    @Test("The scale covers points and corridor with headroom, at least three minimum spans wide")
    func sr_e5b2ef5e_ak_qztz_scaleCoversEverything() throws {
        let scale = try #require(RideMetricHistory.scale(
            points: [250, nil, 262], corridor: TargetCorridor.Range(250, 270), minimumSpan: 10
        ))
        // Span 30 (3 × 10 beats the 20 W data span), centred on 260, ×1.15.
        #expect(abs(scale.lowerBound - 242.75) < 0.001)
        #expect(abs(scale.upperBound - 277.25) < 0.001)
        #expect(RideMetricHistory.fraction(of: 260, in: scale) == 0.5)
        #expect(RideMetricHistory.fraction(of: 500, in: scale) == 1)
    }

    @Test("The scale never goes below zero and is nil without data")
    func sr_e5b2ef5e_ak_qztz_scaleClampsAtZero() throws {
        let scale = try #require(RideMetricHistory.scale(points: [0, 2], corridor: nil, minimumSpan: 10))
        #expect(scale.lowerBound == 0)
        #expect(abs(scale.upperBound - 34.5) < 0.001)
        #expect(RideMetricHistory.scale(points: [nil, nil], corridor: nil, minimumSpan: 10) == nil)
    }
}
