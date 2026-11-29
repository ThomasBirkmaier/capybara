import Testing
import Foundation
@testable import CapybaraTraining

/// The calm trend behind the history charts (issue #724).
@Suite("SmoothedTrend")
struct SmoothedTrendTests {

    private func date(_ day: Double) -> Date {
        Date(timeIntervalSince1970: day * 86_400)
    }

    private func readings(_ values: [(Double, Double)]) -> [SmoothedTrend.Reading] {
        values.map { SmoothedTrend.Reading(date: date($0.0), value: $0.1) }
    }

    @Test("Constant readings give a flat trend with no band")
    func sr_3820e8f8_ak_fhbj_constant() throws {
        let segments = SmoothedTrend.segments(readings((0..<10).map { (Double($0) * 7, 100) }))
        let segment = try #require(segments.first)
        #expect(segments.count == 1)
        #expect(segment.first?.date == date(0))
        #expect(segment.last?.date == date(63))
        for sample in segment {
            #expect(abs(sample.value - 100) < 1e-9)
            #expect(abs(sample.high - sample.low) < 0.01)
        }
    }

    @Test("Alternating heavy and light days even out, the band covers the spread")
    func sr_3820e8f8_ak_fhbj_alternating() throws {
        let values = (0..<20).map { (Double($0) * 4, $0.isMultiple(of: 2) ? 100.0 : 80.0) }
        let segment = try #require(SmoothedTrend.segments(readings(values)).first)
        let middle = segment[segment.count / 2]
        #expect(abs(middle.value - 90) < 1.5)
        #expect(middle.low < 90 && middle.high > 90)
        #expect(middle.high - middle.low > 10 && middle.high - middle.low < 20)
    }

    @Test("A steady rise is followed to its newest reading, not averaged behind it")
    func sr_3820e8f8_ak_fhbj_rise() throws {
        let values = (0..<15).map { (Double($0) * 5, 100 + Double($0) * 1.5) }
        let segment = try #require(SmoothedTrend.segments(readings(values)).first)
        let newest = try #require(segment.last)
        #expect(newest.date == date(70))
        #expect(abs(newest.value - 121) < 0.5)
        #expect(newest.high - newest.low < 0.5)
    }

    @Test("A long break splits the trend into two segments")
    func sr_3820e8f8_ak_ybk2_gap() {
        let early = (0..<8).map { (Double($0) * 5, 80.0) }
        let late = (0..<8).map { (300 + Double($0) * 5, 90.0) }
        let segments = SmoothedTrend.segments(readings(early + late))
        #expect(segments.count == 2)
        #expect(segments.last.map { abs(($0.last?.value ?? 0) - 90) < 1e-6 } == true)
    }

    @Test("Too few readings draw no trend; order and non-finite values don't matter")
    func sr_3820e8f8_ak_ybk2_sparse() {
        #expect(SmoothedTrend.segments([]).isEmpty)
        #expect(SmoothedTrend.segments(readings([(0, 100)])).isEmpty)
        let shuffled = readings([(14, 100), (0, 100), (7, 100), (21, .nan)])
        let segments = SmoothedTrend.segments(shuffled)
        #expect(segments.count == 1)
        #expect(segments.first?.first?.date == date(0))
        #expect(segments.first?.last?.date == date(14))
    }
}
