import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #726: the best power per duration of a period against all time.
@Suite("PowerCurve")
struct PowerCurveTests {
    private let calendar = TrainingLoad.weekCalendar

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 18)) ?? Date()
    }

    /// One value per duration, all `watts`, except the ones given.
    private func curve(_ watts: Int, _ changes: [Int: Int?] = [:]) -> [Int?] {
        PowerCurve.durations.indices.map { index in changes[index] ?? watts }
    }

    @Test("A ride's curve: rolling means, gaps as 0 W, nothing beyond its length")
    func sr_e117c717_ak_dznb_rideCurve() throws {
        // 20 minutes at 200 W with a 15-s 600 W sprint and a gap of 10 s.
        var power: [Int?] = Array(repeating: 200, count: 1_200)
        for second in 100..<115 { power[second] = 600 }
        for second in 600..<610 { power[second] = nil }
        let curve = PowerCurve.curve(power: power)
        #expect(curve.count == PowerCurve.durations.count)
        #expect(curve[0] == 600)
        // 30 s: the sprint and 15 s at 200 W around it.
        #expect(curve[1] == 400)
        // 20 min: the whole ride, the gap at 0 W.
        let total = 1_185 * 200 + 15 * 600 - 10 * 200
        #expect(curve[8] == Int((Double(total) / 1_200).rounded()))
        // Longer than the ride: no value.
        #expect(curve[9] == nil)
        #expect(curve[11] == nil)
        // The same rule as the existing bests.
        #expect(curve[2] == RideBests.bests(power: power, heartRate: []).oneMinute)
        #expect(curve[5] == RideBests.bests(power: power, heartRate: []).fiveMinutes)
        #expect(PowerCurve.curve(power: [nil, nil, nil]).isEmpty)
        #expect(PowerCurve.curve(power: []).isEmpty)
    }

    @Test("The envelope keeps each duration's highest value and the first day it was ridden")
    func sr_e117c717_ak_dznb_envelope() {
        let rides = [
            PowerCurve.RideCurve(date: date(2026, 11, 3), watts: curve(200, [0: 500, 11: nil])),
            PowerCurve.RideCurve(date: date(2026, 11, 10), watts: curve(220, [0: 400, 11: nil])),
            PowerCurve.RideCurve(date: date(2026, 11, 17), watts: curve(220, [0: 300, 11: 180])),
            PowerCurve.RideCurve(date: date(2026, 11, 20), watts: [])
        ]
        let envelope = PowerCurve.envelope(rides)
        #expect(envelope.rides == 3)
        #expect(envelope.watts[0] == 500)
        #expect(envelope.dates[0] == date(2026, 11, 3))
        // 220 W twice: the first day stays.
        #expect(envelope.watts[5] == 220)
        #expect(envelope.dates[5] == date(2026, 11, 10))
        #expect(envelope.watts[11] == 180)
        let week = DateInterval(start: date(2026, 11, 16), end: date(2026, 11, 23))
        let inWeek = PowerCurve.envelope(rides, in: week)
        #expect(inWeek.rides == 1)
        #expect(inWeek.watts[0] == 300)
        #expect(PowerCurve.envelope([], in: week).isEmpty)
        let shares = inWeek.shares(of: envelope)
        #expect(shares[0] == 0.6)
        #expect(shares[5] == 1)
    }

    @Test("A period against all time: its rides, the period before and the paging")
    func sr_e117c717_ak_kn8x_overview() throws {
        let rides = [
            PowerCurve.RideCurve(date: date(2026, 10, 14), watts: curve(250, [0: 800])),
            PowerCurve.RideCurve(date: date(2026, 11, 11), watts: curve(200, [0: 400])),
            PowerCurve.RideCurve(date: date(2026, 11, 25), watts: curve(180, [0: 380, 11: nil])),
            // After now: not counted.
            PowerCurve.RideCurve(date: date(2026, 11, 28), watts: curve(400))
        ]
        let now = date(2026, 11, 26)
        let week = PowerCurve.overview(rides: rides, scale: .week, anchor: now, now: now, calendar: calendar)
        #expect(week.period.rides == 1)
        #expect(week.period.watts[0] == 380)
        #expect(week.previous.rides == 0)
        #expect(week.allTime.watts[0] == 800)
        #expect(week.allTime.watts[5] == 250)
        #expect(week.canGoBack)
        #expect(!week.canGoForward)

        let month = PowerCurve.overview(rides: rides, scale: .month, anchor: now, now: now, calendar: calendar)
        #expect(month.period.rides == 2)
        #expect(month.period.watts[0] == 400)
        #expect(month.previous.watts[0] == 800)

        let october = PowerCurve.overview(
            rides: rides, scale: .month, anchor: date(2026, 10, 15), now: now, calendar: calendar
        )
        #expect(!october.canGoBack)
        #expect(october.canGoForward)
        #expect(october.period.watts[0] == 800)

        let empty = PowerCurve.overview(rides: [], scale: .year, anchor: now, now: now, calendar: calendar)
        #expect(empty.allTime.isEmpty)
    }

    @Test("The curve keeps one watt axis on every page of a view")
    func sr_e117c717_ak_mjgt_sameAxisWhilePaging() throws {
        let rides = [
            PowerCurve.RideCurve(date: date(2026, 10, 14), watts: curve(250, [0: 800])),
            PowerCurve.RideCurve(date: date(2026, 11, 11), watts: curve(200, [0: 400])),
            PowerCurve.RideCurve(date: date(2026, 11, 25), watts: curve(180, [0: 380, 11: nil])),
            // After now: not counted.
            PowerCurve.RideCurve(date: date(2026, 11, 28), watts: curve(100))
        ]
        let now = date(2026, 11, 26)
        func overview(_ scale: TrainingTime.Scale, _ anchor: Date) -> PowerCurve.Overview {
            PowerCurve.overview(rides: rides, scale: scale, anchor: anchor, now: now, calendar: calendar)
        }
        // Weeks: the lowest week shows 180 W, the best of all time is 800 W, on every page.
        for anchor in [date(2026, 10, 14), date(2026, 11, 4), date(2026, 11, 11), now] {
            let week = overview(.week, anchor)
            #expect(week.axisWatts == 180...800)
            let axis = try #require(week.axisWatts)
            let shown = (week.period.watts + week.previous.watts + week.allTime.watts).compactMap { $0 }
            #expect(shown.allSatisfy { axis.contains($0) })
        }
        // Months: November's best is 200 W from 30 s on, October's 250 W.
        #expect(overview(.month, date(2026, 10, 15)).axisWatts == 200...800)
        #expect(overview(.month, now).axisWatts == 200...800)
        // Years: one year, 250 W at its lowest.
        #expect(overview(.year, now).axisWatts == 250...800)
        #expect(overview(.year, now).axisWatts == overview(.year, date(2025, 6, 1)).axisWatts)
        // No ride, no axis: the page falls back to its default.
        let empty = PowerCurve.overview(rides: [], scale: .week, anchor: now, now: now, calendar: calendar)
        #expect(empty.axisWatts == nil)
    }

    @Test("Radar: a shared square-root scale up to the best value, rounded up to 50 W")
    func sr_e117c717_ak_y5p6_radar() {
        let allTime = PowerCurve.Envelope(
            watts: curve(180, [0: 925]), dates: Array(repeating: nil, count: 12), rides: 1
        )
        #expect(PowerCurve.radarScaleMax(allTime) == 950)
        #expect(PowerCurve.radarScaleMax(.empty) == 50)
        #expect(PowerCurve.radarRadius(watts: 950, scaleMax: 950) == 1)
        #expect(abs(PowerCurve.radarRadius(watts: 237, scaleMax: 948) - 0.5) < 0.001)
        #expect(PowerCurve.radarRadius(watts: 0, scaleMax: 950) == 0)
        #expect(PowerCurve.radarRadius(watts: 2_000, scaleMax: 950) == 1)
    }

    @Test("Areas cover every spoke once, in order")
    func sr_e117c717_ak_y5p6_areas() {
        let spokes = PowerCurve.Area.allCases.flatMap { Array($0.spokes) }
        #expect(spokes == Array(PowerCurve.durations.indices))
    }

    @Test("Paging steps a period and follows today again once back at it; spokes by log distance")
    func sr_e117c717_ak_kn8x_pagingAndSpokes() throws {
        let now = date(2026, 11, 26)
        let lastWeek = try #require(PowerCurve.anchor(.week, from: nil, by: -1, now: now, calendar: calendar))
        #expect(TrainingTime.period(.week, containing: lastWeek, calendar: calendar).contains(date(2026, 11, 18)))
        #expect(PowerCurve.anchor(.week, from: lastWeek, by: 1, now: now, calendar: calendar) == nil)
        #expect(PowerCurve.nearestIndex(seconds: 15) == 0)
        #expect(PowerCurve.nearestIndex(seconds: 70) == 2)
        #expect(PowerCurve.nearestIndex(seconds: 1_000) == 7)
        #expect(PowerCurve.nearestIndex(seconds: 10_000) == 11)
        #expect(PowerCurve.nearestIndex(seconds: 0) == 0)
    }

    @Test("Reading the curve gives the period's watts with their share, the best with its day and the period before")
    func sr_e117c717_ak_n66r_reading() {
        let rides = [
            PowerCurve.RideCurve(date: date(2026, 10, 14), watts: curve(250, [0: 800])),
            PowerCurve.RideCurve(date: date(2026, 11, 11), watts: curve(200, [0: 400])),
            PowerCurve.RideCurve(date: date(2026, 11, 25), watts: curve(180, [0: 380]))
        ]
        let now = date(2026, 11, 26)
        let november = PowerCurve.overview(rides: rides, scale: .month, anchor: now, now: now, calendar: calendar)
        let sprint = november.reading(at: 0)
        #expect(sprint.index == 0)
        #expect(sprint.periodWatts == 400)
        #expect(sprint.share == 0.5)
        #expect(sprint.bestWatts == 800)
        #expect(sprint.bestDate == date(2026, 10, 14))
        #expect(sprint.previousWatts == 800)
        let fiveMinutes = november.reading(at: 5)
        #expect(fiveMinutes.periodWatts == 200)
        #expect(fiveMinutes.share == 0.8)
        #expect(fiveMinutes.bestWatts == 250)
        #expect(fiveMinutes.previousWatts == 250)
        // An index beyond the spokes reads the nearest one.
        #expect(november.reading(at: 99).index == PowerCurve.durations.count - 1)
        #expect(november.reading(at: -1).index == 0)
    }

    @Test("Reading a duration the period has no ride for still gives the best with its day")
    func sr_e117c717_ak_x8xx_readingWithoutRide() {
        let rides = [
            PowerCurve.RideCurve(date: date(2026, 10, 14), watts: curve(250, [0: 800])),
            // November's only ride is shorter than 60 min.
            PowerCurve.RideCurve(date: date(2026, 11, 11), watts: curve(200, [11: nil]))
        ]
        let now = date(2026, 11, 26)
        let november = PowerCurve.overview(rides: rides, scale: .month, anchor: now, now: now, calendar: calendar)
        let hour = november.reading(at: 11)
        #expect(hour.periodWatts == nil)
        #expect(hour.share == nil)
        #expect(hour.bestWatts == 250)
        #expect(hour.bestDate == date(2026, 10, 14))
        // A week without any ride.
        let week = PowerCurve.overview(
            rides: rides, scale: .week, anchor: date(2026, 11, 25), now: now, calendar: calendar
        )
        #expect(week.period.rides == 0)
        let empty = week.reading(at: 0)
        #expect(empty.periodWatts == nil)
        #expect(empty.share == nil)
        #expect(empty.bestWatts == 800)
        #expect(empty.bestDate == date(2026, 10, 14))
    }

    @Test("Bests all below 10 W still give a watt axis that starts at 10 W and is at least 1 W tall")
    func sr_e117c717_ak_dk31_axisWithSmallValues() {
        let tiny = PowerCurve.axisDomain(6...6)
        #expect(tiny.lowerBound == 10)
        #expect(tiny.upperBound >= 11)
        let zero = PowerCurve.axisDomain(0...0)
        #expect(zero.lowerBound == 10)
        #expect(zero.upperBound - zero.lowerBound >= 1)
        let usual = PowerCurve.axisDomain(200...400)
        #expect(usual.lowerBound == 170)
        #expect(abs(usual.upperBound - 432) < 0.001)
        let none = PowerCurve.axisDomain(nil)
        #expect(none.lowerBound == 85)
        #expect(abs(none.upperBound - 1_080) < 0.001)
    }

    @Test("An imported ride's fingerprint stores the curve of its power filled over short gaps")
    func sr_a9c8703d_ak_bh7j_fingerprint() {
        let start = date(2026, 11, 1)
        // 15 minutes at 210 W, a 2-s gap every 61 s (filled) and one of 40 s (counted as 0 W).
        let points = (0..<900).map { second -> ActivityPoint in
            let gap = second % 61 < 2 || (400..<440).contains(second)
            return ActivityPoint(
                time: start.addingTimeInterval(TimeInterval(second)), latitude: nil, longitude: nil,
                distance: nil, heartRate: nil, power: gap ? nil : 210
            )
        }
        let series = ActivitySeries(points: points, start: start)
        let fingerprint = RideFingerprint(series: series, distanceMeters: nil)
        #expect(fingerprint.curve == PowerCurve.curve(power: ActivityAnalysis.filled(series.power)))
        #expect(fingerprint.curve != PowerCurve.curve(power: series.power))
        #expect(RideFingerprint(power: [], heartRate: []).curve == [])
    }
}
