import Testing
import Foundation
@testable import CapybaraTraining

/// The history of one unit (issue #474): change and verdict per figure, the sentence at the
/// top, the selection of two rides, and laying two rides onto one time axis.
@Suite("RideTrend")
@MainActor
struct RideTrendTests {

    private static func summary(
        efficiency: Double? = nil, power: Double? = nil, heartRate: Double? = nil,
        cadence: Double? = nil, decoupling: Double? = nil, intervalHeartRates: [Double] = []
    ) -> RideAnalysis.Summary {
        let start = Date(timeIntervalSince1970: 0)
        var summary = RideAnalysis.summarize(
            result: RideResult(source: .manual, startedAt: start, finishedAt: start, durationSeconds: 600),
            planned: [], samples: nil, profile: nil
        )
        summary.efficiency = efficiency
        summary.workPower = power
        summary.workHeartRate = heartRate
        summary.workCadence = cadence
        summary.decouplingPercent = decoupling
        summary.intervals = intervalHeartRates.enumerated().map { index, heartRate in
            RideAnalysis.Interval(index: index, name: "I\(index + 1)", seconds: 480, avgHeartRate: heartRate)
        }
        return summary
    }

    private static func point(_ day: Int, _ summary: RideAnalysis.Summary, rpe: Double? = nil) -> RideTrend.Point {
        RideTrend.Point(
            dayID: UUID(), date: Date(timeIntervalSince1970: Double(day) * 86_400), formPercent: 0,
            thresholdWatts: nil, summary: summary, rpe: rpe
        )
    }

    @Test("A change runs from the first to the last ride that has the figure")
    func sr_88a8e2ca_ak_rkxf_change() throws {
        let points = [
            Self.point(0, Self.summary(power: 240, heartRate: 160)),
            Self.point(7, Self.summary(heartRate: 158)),
            Self.point(14, Self.summary(power: 255, heartRate: 154, cadence: 90))
        ]
        let power = try #require(RideTrend.change(points, .power))
        #expect(power.delta == 15)
        #expect(power.verdict == .better)
        let heartRate = try #require(RideTrend.change(points, .heartRate))
        #expect(heartRate.delta == -6)
        #expect(heartRate.verdict == .better)
        #expect(RideTrend.change(points, .cadence) == nil)
    }

    @Test("Less is better for heart rate, decoupling, drift and RPE; cadence isn't rated")
    func sr_88a8e2ca_ak_rkxf_verdicts() {
        #expect(RideTrend.verdict(first: 5, last: 2, RideTrend.Metric.decoupling.higherIsBetter) == .better)
        #expect(RideTrend.verdict(first: 1.4, last: 1.3, RideTrend.Metric.efficiency.higherIsBetter) == .worse)
        #expect(RideTrend.verdict(first: 88, last: 92, RideTrend.Metric.cadence.higherIsBetter) == .unrated)
        #expect(RideTrend.verdict(first: 7, last: 7, RideTrend.Metric.rpe.higherIsBetter) == .same)
        #expect(RideTrend.Metric.charts.count == 5)
        #expect(Set(RideTrend.Metric.charts + RideTrend.Metric.tiles).count == RideTrend.Metric.allCases.count)
    }

    @Test("Heart-rate drift is the last interval against the first")
    func sr_88a8e2ca_ak_rkxf_drift() {
        #expect(RideTrend.heartRateDrift(Self.summary(intervalHeartRates: [150, 155, 159])) == 9)
        #expect(RideTrend.heartRateDrift(Self.summary(intervalHeartRates: [150])) == nil)
        let point = Self.point(0, Self.summary(), rpe: 7)
        #expect(RideTrend.Metric.rpe.value(point) == 7)
    }

    @Test("The sentence says fitter, less fit or about the same from the efficiency")
    func sr_88a8e2ca_ak_bpmj_headline() {
        let first = Self.point(0, Self.summary(efficiency: 1.50, power: 240, heartRate: 160, decoupling: 6))
        let fitter = Self.point(30, Self.summary(efficiency: 1.66, power: 255, heartRate: 154, decoupling: 3))
        #expect(RideTrend.headline([first, fitter])
            == .fitter(powerDelta: 15, heartRateDelta: -6, decouplingHalved: true))
        let worse = Self.point(30, Self.summary(efficiency: 1.40, power: 230, heartRate: 164))
        #expect(RideTrend.headline([first, worse]) == .lessFit(powerDelta: -10, heartRateDelta: 4))
        let same = Self.point(30, Self.summary(efficiency: 1.51, power: 240, heartRate: 159))
        #expect(RideTrend.headline([first, same]) == .same)
        #expect(RideTrend.headline([first]) == .tooFew)
    }

    @Test("Two or three rides call a change from 6 %, first against last (issue #748)")
    func sr_88a8e2ca_ak_bpmj_efficiencySingleRides() throws {
        let first = Self.point(0, Self.summary(efficiency: 1.50, power: 240, heartRate: 160))
        // +5 % is inside what two single rides scatter by: about the same.
        let five = Self.point(30, Self.summary(efficiency: 1.575, power: 245, heartRate: 157))
        #expect(RideTrend.efficiencyChange([first, five])?.verdict == .same)
        #expect(RideTrend.headline([first, five]) == .same)
        // +7 % and −7 % are beyond it.
        let seven = Self.point(30, Self.summary(efficiency: 1.605, power: 250, heartRate: 157))
        #expect(RideTrend.efficiencyChange([first, seven])?.verdict == .better)
        #expect(RideTrend.headline([first, seven])
            == .fitter(powerDelta: 10, heartRateDelta: -3, decouplingHalved: false))
        let lower = Self.point(30, Self.summary(efficiency: 1.395, power: 230, heartRate: 163))
        #expect(RideTrend.efficiencyChange([first, lower])?.verdict == .worse)
        #expect(RideTrend.headline([first, lower]) == .lessFit(powerDelta: -10, heartRateDelta: 3))
        // Three rides still compare first with last; a ride without heart rate doesn't count.
        let noHeartRate = Self.point(10, Self.summary(power: 300))
        let middle = Self.point(20, Self.summary(efficiency: 1.80, power: 260, heartRate: 150))
        let three = try #require(RideTrend.efficiencyChange([first, noHeartRate, middle, five]))
        #expect(three.first == 1.50 && three.last == 1.575)
        #expect(three.verdict == .same)
        #expect(RideTrend.efficiencyChange([first, noHeartRate]) == nil)
        #expect(RideTrend.headline([first, noHeartRate]) == .tooFew)
    }

    @Test("From four rides the first two and the last two are averaged and need 4 % (issue #748)")
    func sr_88a8e2ca_ak_bpmj_efficiencyAveragedRides() throws {
        func points(_ values: [(efficiency: Double, power: Double, heartRate: Double)]) -> [RideTrend.Point] {
            values.enumerated().map { index, value in
                Self.point(
                    index * 7,
                    Self.summary(efficiency: value.efficiency, power: value.power, heartRate: value.heartRate)
                )
            }
        }
        // The last ride alone is 6 % up, but the last two only 3 % on the first two.
        let lucky = points([
            (1.50, 240, 160), (1.50, 240, 160), (1.52, 240, 158), (1.50, 240, 160), (1.59, 254, 160)
        ])
        let change = try #require(RideTrend.efficiencyChange(lucky))
        #expect(abs(change.first - 1.50) < 1e-9 && abs(change.last - 1.545) < 1e-9)
        #expect(change.verdict == .same)
        #expect(RideTrend.headline(lucky) == .same)
        // 4.3 % on the means: fitter, with power and heart rate between the same rides.
        let fitter = points([
            (1.50, 240, 160), (1.52, 244, 160), (1.53, 245, 160), (1.56, 250, 160), (1.59, 254, 158)
        ])
        #expect(RideTrend.efficiencyChange(fitter)?.verdict == .better)
        #expect(RideTrend.headline(fitter) == .fitter(powerDelta: 10, heartRateDelta: -1, decouplingHalved: false))
        // −4.9 % on the means.
        let slower = points([(1.55, 248, 160), (1.53, 245, 160), (1.47, 236, 161), (1.46, 234, 161)])
        #expect(RideTrend.efficiencyChange(slower)?.verdict == .worse)
    }

    @Test("Two rides at most are ticked; a third replaces the one ticked first")
    func sr_88a8e2ca_ak_by8j_selection() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        #expect(RideTrend.toggle(a, in: []) == [a])
        #expect(RideTrend.toggle(b, in: [a]) == [a, b])
        #expect(RideTrend.toggle(c, in: [a, b]) == [b, c])
        #expect(RideTrend.toggle(b, in: [b, c]) == [c])
    }

    @Test("Two rides line up by segment, so a longer segment doesn't shift the rest")
    func sr_88a8e2ca_ak_by8j_alignment() {
        // The axis: 4 s warm-up, 4 s interval. The ride took 8 s for the warm-up.
        let axis = [
            RideMetrics.Span(index: 0, start: 0, end: 4), RideMetrics.Span(index: 1, start: 4, end: 8)
        ]
        let spans = [
            RideMetrics.Span(index: 0, start: 0, end: 8), RideMetrics.Span(index: 1, start: 8, end: 12)
        ]
        let series: [Int?] = [100, 100, 110, 110, 120, 120, 130, 130, 300, 301, 302, 303]
        let aligned = RideTrend.aligned(series, spans: spans, onto: axis)
        #expect(aligned == [100, 110, 120, 130, 300, 301, 302, 303])

        // A segment the ride never reached stays empty.
        let short = RideTrend.aligned(series, spans: [spans[0]], onto: axis)
        #expect(short.suffix(4).allSatisfy { $0 == nil })
    }

    @Test("A pair compares the averages in the intervals")
    func sr_88a8e2ca_ak_by8j_pair() throws {
        let newer = Self.summary(power: 255, heartRate: 154, cadence: 91)
        let older = Self.summary(power: 240, heartRate: 160)
        let pair = RideTrend.pair(newer: newer, older: older)
        #expect(try #require(pair.power).change == 15)
        #expect(try #require(pair.heartRate).change == -6)
        #expect(pair.cadence == nil)
    }
}
