import Testing
import Foundation
@testable import CapybaraTraining

/// What a chart shows under the finger (issue #865, SR-111e18).
@Suite("ChartReadout")
struct ChartReadoutTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// Noon of the given day of December 2026.
    private func day(_ number: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: number, hour: hour)) ?? Date()
    }

    private func sample(_ date: Date, _ value: Double) -> SmoothedTrend.Sample {
        SmoothedTrend.Sample(date: date, value: value, low: value - 1, high: value + 1)
    }

    @Test("The finger between two points picks the nearer one, the earlier on a tie")
    func sr_111e18_ak_kp5z_nearestPoint() {
        let positions = [0.0, 1, 2, 3]
        #expect(ChartReadout.nearestIndex(to: 1.3, in: positions) == 1)
        #expect(ChartReadout.nearestIndex(to: 1.7, in: positions) == 2)
        #expect(ChartReadout.nearestIndex(to: 1.5, in: positions) == 1)
        // Unsorted positions: the tie still goes to the earlier position, not the earlier index.
        #expect(ChartReadout.nearestIndex(to: 1.5, in: [2.0, 1.0]) == 1)
        #expect(ChartReadout.nearestIndex(to: 1.5, in: [2.0, .nan, 1.0]) == 2)
    }

    @Test("The finger before the first or after the last point picks that point")
    func sr_111e18_ak_mq0r_edges() {
        let positions = [10.0, 20, 30]
        #expect(ChartReadout.nearestIndex(to: -50, in: positions) == 0)
        #expect(ChartReadout.nearestIndex(to: 400, in: positions) == 2)
        let dates = [day(3), day(10)]
        #expect(ChartReadout.nearestIndex(to: day(1), in: dates, calendar: calendar) == 0)
        #expect(ChartReadout.nearestIndex(to: day(28), in: dates, calendar: calendar) == 1)
    }

    @Test("Any time of a day with a point picks that day's point")
    func sr_111e18_ak_q1ws_byDay() {
        let dates = [day(3, hour: 18), day(4, hour: 7)]
        // Late on the 3rd is nearer the 4th's morning point by the clock, but the 3rd has a point.
        #expect(ChartReadout.nearestIndex(to: day(3, hour: 23), in: dates, calendar: calendar) == 0)
        #expect(ChartReadout.nearestIndex(to: day(4, hour: 0), in: dates, calendar: calendar) == 1)
        #expect(ChartReadout.nearestIndex(to: day(4, hour: 23), in: dates, calendar: calendar) == 1)
    }

    @Test("The trend reads only inside its line, at the sample nearest the day")
    func sr_111e18_ak_qg2p_trend() {
        let segments = [
            [sample(day(1), 100), sample(day(5), 102), sample(day(9), 104)],
            [sample(day(20), 110), sample(day(24), 111)]
        ]
        #expect(ChartReadout.trendSample(at: day(6), in: segments, calendar: calendar)?.value == 102)
        #expect(ChartReadout.trendSample(at: day(8), in: segments, calendar: calendar)?.value == 104)
        #expect(ChartReadout.trendSample(at: day(9, hour: 22), in: segments, calendar: calendar)?.value == 104)
        #expect(ChartReadout.trendSample(at: day(14), in: segments, calendar: calendar) == nil)
        #expect(ChartReadout.trendSample(at: day(24), in: segments, calendar: calendar)?.value == 111)
        #expect(ChartReadout.trendSample(at: day(25), in: segments, calendar: calendar) == nil)
        #expect(ChartReadout.trendSample(at: day(6), in: [], calendar: calendar) == nil)
    }

    @Test("A step line reads the last step on or before the day, nothing before its first")
    func sr_111e18_ak_hv1r_steps() {
        let steps: [(date: Date, value: Int)] = [(day(10, hour: 9), 250), (day(20), 260), (day(20, hour: 15), 265)]
        #expect(ChartReadout.stepValue(at: day(9), in: steps, calendar: calendar) == nil)
        #expect(ChartReadout.stepValue(at: day(10, hour: 1), in: steps, calendar: calendar) == 250)
        #expect(ChartReadout.stepValue(at: day(19), in: steps, calendar: calendar) == 250)
        #expect(ChartReadout.stepValue(at: day(20, hour: 8), in: steps, calendar: calendar) == 265)
        #expect(ChartReadout.stepValue(at: day(31), in: steps, calendar: calendar) == 265)
    }

    @Test("A ride trace reads the 10-second sample covering the time, clamped to the ride")
    func sr_111e18_ak_cc7c_trace() {
        #expect(ChartReadout.sampleIndex(at: 0, step: 10, count: 6) == 0)
        #expect(ChartReadout.sampleIndex(at: 9.9, step: 10, count: 6) == 0)
        #expect(ChartReadout.sampleIndex(at: 10, step: 10, count: 6) == 1)
        #expect(ChartReadout.sampleIndex(at: 47, step: 10, count: 6) == 4)
        #expect(ChartReadout.sampleIndex(at: -3, step: 10, count: 6) == 0)
        #expect(ChartReadout.sampleIndex(at: 900, step: 10, count: 6) == 5)
    }

    @Test("A chart without points shows nothing")
    func sr_111e18_ak_kb2n_empty() {
        #expect(ChartReadout.nearestIndex(to: 3, in: []) == nil)
        #expect(ChartReadout.nearestIndex(to: day(3), in: [], calendar: calendar) == nil)
        #expect(ChartReadout.sampleIndex(at: 30, step: 10, count: 0) == nil)
        #expect(ChartReadout.sampleIndex(at: 30, step: 0, count: 5) == nil)
        #expect(ChartReadout.trendSample(at: day(3), in: [[]], calendar: calendar) == nil)
        #expect(ChartReadout.stepValue(at: day(3), in: [(date: Date, value: Int)](), calendar: calendar) == nil)
    }
}
