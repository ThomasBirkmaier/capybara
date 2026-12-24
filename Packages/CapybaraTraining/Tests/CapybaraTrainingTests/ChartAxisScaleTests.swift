import Testing
import Foundation
@testable import CapybaraTraining

/// The axes of the history charts (issue #1101, SR-b48605): a value axis of at least a tenth of
/// the value, whole days on a short time axis, and every day's mark inside it.
@Suite("ChartAxisScale")
struct ChartAxisScaleTests {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }

    /// The given hour of a day of December 2026.
    private func day(_ number: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: number, hour: hour)) ?? Date()
    }

    private func close(_ value: Double, _ expected: Double) -> Bool {
        abs(value - expected) < 1e-9
    }

    @Test("a small change gets a tenth of the value, a large one its range and a tenth each side")
    func sr_b48605_ak_v5mv_spanOfTheChange() {
        // MAP five watts lower: no longer the whole height.
        let small = ChartAxisScale.valueDomain([315, 312, 310])
        #expect(close(small.upperBound - small.lowerBound, 31.5))
        #expect(close((small.lowerBound + small.upperBound) / 2, 312.5))
        let large = ChartAxisScale.valueDomain([200, 260, 300])
        #expect(close(large.lowerBound, 190))
        #expect(close(large.upperBound, 310))
        // A trend's band counts like a value: it widens the axis around all of them.
        let withBand = ChartAxisScale.valueDomain([100, 101, 95, 106])
        #expect(close(withBand.lowerBound, 93.9))
        #expect(close(withBand.upperBound, 107.1))
    }

    @Test("equal values, values near zero and none keep an axis that doesn't reach below zero")
    func sr_b48605_ak_cd87_flatNearZeroAndEmpty() {
        let flat = ChartAxisScale.valueDomain([120, 120, 120])
        #expect(close(flat.lowerBound, 114))
        #expect(close(flat.upperBound, 126))
        // Only rounding noise apart, as the trend of a constant value: still one value.
        let noisy = ChartAxisScale.valueDomain([100, 100 + 3e-13])
        #expect(close(noisy.upperBound - noisy.lowerBound, 10))
        // Small values: at least 2 units, cut at zero.
        let reps = ChartAxisScale.valueDomain([8, 8.5])
        #expect(close(reps.lowerBound, 7.25))
        #expect(close(reps.upperBound, 9.25))
        let nearZero = ChartAxisScale.valueDomain([0.5])
        #expect(nearZero.lowerBound == 0)
        #expect(close(nearZero.upperBound, 1.5))
        let zero = ChartAxisScale.valueDomain([0, 0])
        #expect(zero.lowerBound == 0)
        #expect(close(zero.upperBound, 1))
        // Values below zero keep their part of the axis.
        let negative = ChartAxisScale.valueDomain([-1, -0.5])
        #expect(close(negative.lowerBound, -1.75))
        #expect(close(negative.upperBound, 0.25))
        #expect(ChartAxisScale.valueDomain([]) == 0...1)
        #expect(ChartAxisScale.valueDomain([.nan, .infinity]) == 0...1)
    }

    @Test("a short time axis names the middle of its whole days, at most four, a long one none")
    func sr_b48605_ak_dkvv_dayTicks() {
        // A day and a half, 19 December 9:00 to 20 December 21:00: both days, no hours.
        let short = ChartAxisScale.dayTicks(from: day(19, hour: 9), to: day(20, hour: 21), calendar: calendar)
        #expect(short == [day(19, hour: 12), day(20, hour: 12)])
        // Ten days: every third day, four names.
        let tenDays = ChartAxisScale.dayTicks(from: day(1), to: day(11), calendar: calendar)
        #expect(tenDays == [day(1, hour: 12), day(4, hour: 12), day(7, hour: 12), day(10, hour: 12)])
        // Three weeks: the chart's own marks.
        #expect(ChartAxisScale.dayTicks(from: day(1), to: day(22), calendar: calendar) == nil)
        // Within one morning: its middle, named by its day.
        let morning = ChartAxisScale.dayTicks(from: day(5, hour: 6), to: day(5, hour: 10), calendar: calendar)
        #expect(morning == [day(5, hour: 8)])
        #expect(ChartAxisScale.dayTicks(from: day(5), to: day(5), calendar: calendar) == [day(5)])
    }

    @Test("the middle of every marked day lies inside the time axis, whatever the time of day")
    func sr_b48605_ak_bvyg_marksInsideTheTimeAxis() throws {
        // A ride in the evening, its chart opened the next morning: one mark stands six hours
        // before the ride, today's four hours after "now".
        let nextMorning = try #require(
            ExerciseHistory.dateDomain(dates: [day(18, hour: 18), day(19, hour: 8)])
        )
        #expect(nextMorning.contains(day(18, hour: 12)))
        #expect(nextMorning.contains(day(19, hour: 12)))
        // A 1RM entered five days after the last session.
        let entered = OneRepMax.OneRepMaxChange(date: day(15), kilograms: 140)
        let tracked = try #require(ExerciseHistory.trackedDomain(sessions: [day(3), day(10)], changes: [entered]))
        #expect(tracked.contains(day(15, hour: 12)))
        // One entered before the first session leaves the sessions' own axis as it is.
        let earlier = OneRepMax.OneRepMaxChange(date: day(1), kilograms: 130)
        #expect(
            ExerciseHistory.trackedDomain(sessions: [day(3), day(10)], changes: [earlier])
                == ExerciseHistory.dateDomain(dates: [day(3), day(10)])
        )
        #expect(ExerciseHistory.trackedDomain(sessions: [], changes: [entered]) == nil)
    }
}
