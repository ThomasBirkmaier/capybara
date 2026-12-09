import Accessibility
import Foundation
import SwiftUI

/// Review L39: a line chart drawn on a `Canvas`, described for VoiceOver's chart details and
/// Audio Graph: each series' points over the ride's minutes. Swift Charts makes this itself; a
/// canvas has only what it is handed here.
nonisolated struct LineChartAudioDescriptor: AXChartDescriptorRepresentable {
    struct Series {
        let name: String
        let points: [(x: Double, y: Double)]
    }

    let title: String
    let yTitle: String
    let series: [Series]
    /// The points' x is kilometres instead of minutes (a ride compared by distance, #861).
    var byDistance = false

    func makeChartDescriptor() -> AXChartDescriptor {
        let xValues = series.flatMap { $0.points.map(\.x) }
        let yValues = series.flatMap { $0.points.map(\.y) }
        let distance = byDistance
        let xAxis = AXNumericDataAxisDescriptor(
            title: distance ? String(localized: "Distance") : String(localized: "Time"),
            range: Self.range(xValues), gridlinePositions: []
        ) { value in
            distance
                ? String(localized: "\(value.formatted(.number.precision(.fractionLength(1)))) km")
                : String(localized: "\(Int(value.rounded())) min")
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: yTitle, range: Self.range(yValues), gridlinePositions: []
        ) { value in
            "\(Int(value.rounded()))"
        }
        return AXChartDescriptor(
            title: title, summary: nil, xAxis: xAxis, yAxis: yAxis, additionalAxes: [],
            series: series.map { item in
                AXDataSeriesDescriptor(
                    name: item.name, isContinuous: true,
                    dataPoints: item.points.map { AXDataPoint(x: $0.x, y: $0.y) }
                )
            }
        )
    }

    /// One value per `step` seconds, as points over minutes; gaps are left out.
    static func points<Value: BinaryInteger>(_ trace: [Value?], step: Int) -> [(x: Double, y: Double)] {
        trace.enumerated().compactMap { index, value in
            value.map { (x: Double(index * step) / 60, y: Double($0)) }
        }
    }

    static func points(_ trace: [Double?], step: Int) -> [(x: Double, y: Double)] {
        trace.enumerated().compactMap { index, value in
            value.map { (x: Double(index * step) / 60, y: $0) }
        }
    }

    private static func range(_ values: [Double]) -> ClosedRange<Double> {
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        return low < high ? low...high : low...(low + 1)
    }
}
