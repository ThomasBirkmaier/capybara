import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #712: the steady segments of a ride and the running FTP estimate read from them.
@Suite("ThresholdEstimate")
struct ThresholdEstimateTests {

    /// 2026-01-01 00:00 UTC plus `day` days.
    private func date(_ day: Double) -> Date {
        Date(timeIntervalSince1970: 1_767_225_600 + day * 86_400)
    }

    private func series(_ parts: [(seconds: Int, value: Int?)]) -> [Int?] {
        parts.flatMap { Array(repeating: $0.value, count: $0.seconds) }
    }

    /// A ride with a light and a hard segment on the line `60 + 0.5 × W`, moved by `offset` beats.
    private func ride(_ day: Double, offset: Double = 0, light: Double = 120, hard: Double = 190) -> ThresholdEstimate.Ride {
        ThresholdEstimate.Ride(date: date(day), segments: [
            SteadySegment(start: 0, seconds: 600, watts: light, heartRate: 60 + 0.5 * light + offset),
            SteadySegment(start: 900, seconds: 600, watts: hard, heartRate: 60 + 0.5 * hard + offset)
        ])
    }

    /// Six rides in the window before day 60, every second one `noise` beats above the line and
    /// the others as far below.
    private func rides(noise: Double = 0) -> [ThresholdEstimate.Ride] {
        (0..<6).map { ride(10 + Double($0) * 7, offset: $0.isMultiple(of: 2) ? noise : -noise) }
    }

    // MARK: - Segments

    @Test("An even stretch is one segment with its power and heart rate")
    func sr_06d79c86_ak_zvfb_evenStretch() throws {
        let found = SteadySegments.find(power: series([(600, 150)]), heartRate: series([(600, 130)]))
        let only = try #require(found.first)
        #expect(found.count == 1)
        #expect(only == SteadySegment(start: 0, seconds: 600, watts: 150, heartRate: 130, wattsBefore: 0))
    }

    @Test("A step in power ends a segment and starts the next once the power is even again")
    func sr_06d79c86_ak_zvfb_step() throws {
        let found = SteadySegments.find(
            power: series([(600, 120), (600, 190)]), heartRate: series([(600, 120), (600, 150)])
        )
        #expect(found.count == 2)
        let first = try #require(found.first)
        let second = try #require(found.last)
        #expect(first.start == 0)
        #expect(first.seconds == 588)
        #expect(first.watts == 120)
        #expect(first.heartRate == 120)
        #expect(second.start == 618)
        #expect(second.seconds == 582)
        #expect(second.watts == 190)
        #expect(second.heartRate == 150)
        #expect(second.wattsBefore == 122)
    }

    @Test("Too short, too easy or without a heart rate is no segment")
    func sr_06d79c86_ak_zvfb_noSegment() {
        #expect(SteadySegments.find(power: series([(300, 150)]), heartRate: series([(300, 130)])).isEmpty)
        #expect(SteadySegments.find(power: series([(600, 60)]), heartRate: series([(600, 100)])).isEmpty)
        #expect(SteadySegments.find(power: series([(600, 150)]), heartRate: series([(600, nil)])).isEmpty)
        let dropout = series([(300, 130), (300, nil)])
        #expect(SteadySegments.find(power: series([(600, 150)]), heartRate: dropout).isEmpty)
    }

    @Test("A long segment's heart rate is read 20 minutes in, before it drifts")
    func sr_06d79c86_ak_zvfb_drift() throws {
        let found = SteadySegments.find(
            power: series([(3_000, 150)]), heartRate: series([(1_200, 130), (1_800, 140)])
        )
        #expect(try #require(found.first).heartRate == 130)
        #expect(found.first?.seconds == 3_000)
    }

    @Test("Recoveries, late segments and segments after harder riding don't count")
    func sr_06d79c86_ak_wkgw_counted() {
        let light = SteadySegment(start: 0, seconds: 600, watts: 120, heartRate: 120)
        let hard = SteadySegment(start: 700, seconds: 600, watts: 190, heartRate: 155, wattsBefore: 125)
        let recovery = SteadySegment(start: 1_400, seconds: 600, watts: 120, heartRate: 135, wattsBefore: 155)
        let again = SteadySegment(start: 2_100, seconds: 600, watts: 185, heartRate: 158, wattsBefore: 145)
        let late = SteadySegment(start: 3_700, seconds: 600, watts: 190, heartRate: 162, wattsBefore: 150)
        #expect(SteadySegments.counted([light, hard, recovery, again, late]) == [light, hard, again])
        let afterSprints = SteadySegment(start: 600, seconds: 600, watts: 100, heartRate: 130, wattsBefore: 150)
        #expect(SteadySegments.counted([afterSprints]).isEmpty)
        let warmUp = SteadySegment(start: 240, seconds: 600, watts: 100, heartRate: 110, wattsBefore: 150)
        #expect(SteadySegments.counted([warmUp]) == [warmUp])
    }

    // MARK: - The line

    @Test("The line through the window's segments, read at a heart rate")
    func sr_06d79c86_ak_ygg3_line() throws {
        let line = try #require(ThresholdEstimate.line(rides(), at: date(60)))
        #expect(abs(line.slope - 0.5) < 1e-9)
        #expect(abs(line.intercept - 60) < 1e-6)
        #expect(line.rides == 6)
        #expect(abs(line.watts(atHeartRate: 163) - 206) < 1e-6)
        #expect(line.band(atHeartRate: 163) < 1e-6)
    }

    @Test("Scatter between the rides widens the band, more so far from the powers ridden")
    func sr_06d79c86_ak_ygg3_band() throws {
        let line = try #require(ThresholdEstimate.line(rides(noise: 4), at: date(60)))
        #expect(abs(line.slope - 0.5) < 1e-9)
        #expect(abs(line.band(atHeartRate: 163) - 9.05) < 0.05)
        #expect(line.band(atHeartRate: 140) < line.band(atHeartRate: 163))
    }

    @Test("No line from too few rides, too little spread of power, or rides out of the window")
    func sr_06d79c86_ak_ygg3_noLine() {
        #expect(ThresholdEstimate.line(Array(rides().prefix(4)), at: date(60)) == nil)
        let narrow = (0..<6).map { ride(10 + Double($0) * 7, light: 160) }
        #expect(ThresholdEstimate.line(narrow, at: date(60)) == nil)
        #expect(ThresholdEstimate.line(rides(), at: date(30)) == nil)
        #expect(ThresholdEstimate.line(rides(), at: date(10 + 84 + 20)) == nil)
    }

    // MARK: - The estimate

    @Test("The estimate is the heart rate's value, its range held up by the floor")
    func sr_06d79c86_ak_yd6f_current() throws {
        let current = try #require(
            ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 200, thresholdHeartRate: 163, at: date(60))
        )
        #expect(current.watts == 206)
        #expect(current.low == 200)
        #expect(current.high == 215)
        #expect(current.fromHeartRate?.rides == 6)
        let below = try #require(
            ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 180, thresholdHeartRate: 163, at: date(60))
        )
        #expect(below.low == 197)
        let above = try #require(
            ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 220, thresholdHeartRate: 163, at: date(60))
        )
        #expect(above.watts == 220)
        #expect(above.low == 220)
        #expect(above.high == 220)
    }

    @Test("Without a line, an LTHR or a narrow band only the floor is left")
    func sr_06d79c86_ak_yd6f_floorOnly() {
        let floor = ThresholdEstimate.Current(watts: 193, low: 193, high: 193, floorWatts: 193)
        #expect(ThresholdEstimate.current(rides: [], floorWatts: 193, thresholdHeartRate: 163, at: date(60)) == floor)
        #expect(
            ThresholdEstimate.current(rides: rides(), floorWatts: 193, thresholdHeartRate: nil, at: date(60)) == floor
        )
        #expect(
            ThresholdEstimate.current(rides: rides(noise: 20), floorWatts: 193, thresholdHeartRate: 163, at: date(60))
                == floor
        )
        #expect(ThresholdEstimate.current(rides: [], floorWatts: nil, thresholdHeartRate: 163, at: date(60)) == nil)
    }

    @Test("Issue #736: over a gap the last estimate is carried, its band widening each week")
    func sr_a79c4d45_ak_mtbd_carried() throws {
        // The six rides end on day 45; by day 115 only two lie in the window.
        let carried = try #require(
            ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 180, thresholdHeartRate: 163, at: date(115))
        )
        #expect(carried.carriedFrom == date(45))
        #expect(carried.watts == 206)
        let band = try #require(carried.fromHeartRate?.band)
        // Ten full weeks: 1 % of 206 W each on top of the day's 9 W.
        #expect(abs(band - (9.05 + 0.01 * 206 * 10)) < 0.1)
        #expect(carried.low == 180)
        #expect(carried.high == Int((206 + band).rounded()))
        // A floor above the carried value wins.
        let above = try #require(
            ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 240, thresholdHeartRate: 163, at: date(115))
        )
        #expect(above.watts == 240)
        #expect(above.low == 240)
        // Issue #758: after 181 days it is still carried, faded like a past day's estimate; after
        // two years only the floor is left.
        let base = try #require(ThresholdEstimate.fromHeartRate(rides(noise: 4), thresholdHeartRate: 163, at: date(45)))
        let faded = try #require(
            ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 180, thresholdHeartRate: 163, at: date(45 + 181))
        )
        #expect(faded.carriedFrom == date(45))
        #expect(faded.watts == Int((base.watts * PowerProfileTimeline.fade(ageDays: 181)).rounded()))
        #expect(faded.watts < carried.watts)
        #expect(faded.low == 180)
        let late = ThresholdEstimate.current(
            rides: rides(noise: 4), floorWatts: 180, thresholdHeartRate: 163, at: date(45 + 731)
        )
        #expect(late == ThresholdEstimate.Current(watts: 180, low: 180, high: 180, floorWatts: 180))
        // A fresh estimate isn't carried.
        let fresh = ThresholdEstimate.current(rides: rides(noise: 4), floorWatts: 180, thresholdHeartRate: 163, at: date(60))
        #expect(fresh?.carriedFrom == nil)
        // A carried estimate never lowers the FTP.
        let earlier = ThresholdEstimate.current(
            rides: rides(noise: 4), floorWatts: 180, thresholdHeartRate: 163, at: date(101)
        )
        #expect(earlier?.carriedFrom != nil)
        #expect(ThresholdEstimate.proposal(entered: 300, now: carried, earlier: earlier) == nil)
        // Nor does it raise it: upward only its floor counts.
        #expect(ThresholdEstimate.proposal(entered: 150, now: carried, earlier: earlier)?.proposed == 180)
        #expect(ThresholdEstimate.proposal(entered: 178, now: carried, earlier: earlier) == nil)
    }

    @Test("Issue #736: without an entered LTHR it is learned from the hardest fitting ride")
    func sr_fc6b9058_ak_sj3t_learnedThresholdHeartRate() throws {
        let timeline = PowerProfileTimeline(
            history: PowerProfileHistory(), rideStarts: [],
            evidence: [
                // Hard: 195 W of a 200 W FTP.
                .init(date: date(100), twentyMinutePower: 195, twentyMinuteHeartRate: 170),
                // Easy, however high the heart rate.
                .init(date: date(120), twentyMinutePower: 150, twentyMinuteHeartRate: 180),
                // Hard but more than five years before (issue #758).
                .init(date: date(-1_900), twentyMinutePower: 200, twentyMinuteHeartRate: 185)
            ],
            current: PowerProfile(thresholdWatts: 200, maxHeartRate: 183), currentSince: date(-400)
        )
        let learned = try #require(timeline.hardRideThresholdHeartRate(at: date(130)))
        #expect(learned.heartRate == 162)
        #expect(learned.date == date(100))
        #expect(timeline.hardRideThresholdHeartRate(at: date(90)) == nil)

        let reading = try #require(
            ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183), learned: learned)
        )
        #expect(reading.heartRate == 162)
        #expect(reading.source == .learned(date(100)))
        let assumed = try #require(ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183), learned: nil))
        #expect(assumed.heartRate == 163)
        #expect(assumed.source == .assumed)
        let entered = try #require(
            ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183, thresholdHeartRate: 165), learned: learned)
        )
        #expect(entered.heartRate == 165)
        #expect(entered.source == .entered)
        // Below 85 % of the maximum it is no LTHR: the rides were only hard against their own FTP.
        let easy = PowerProfileTimeline.HardRideHeartRate(heartRate: 124, date: date(100))
        let fallback = try #require(ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183), learned: easy))
        #expect(fallback.source == .assumed)
        #expect(ThresholdEstimate.thresholdHeartRate(nil, learned: easy)?.source == .learned(date(100)))
    }

    @Test("A proposal needs the range to clear the entered FTP by a step, now and two weeks ago")
    func sr_8bef63d8_ak_vnxx_proposal() {
        let estimate = ThresholdEstimate.FromHeartRate(watts: 206, band: 9, rides: 6, thresholdHeartRate: 163)
        let now = ThresholdEstimate.Current(watts: 206, low: 197, high: 215, floorWatts: 193, fromHeartRate: estimate)
        let before = ThresholdEstimate.Current(watts: 204, low: 196, high: 212, floorWatts: 193, fromHeartRate: estimate)
        #expect(ThresholdEstimate.proposal(entered: 190, now: now, earlier: before)?.proposed == 195)
        #expect(ThresholdEstimate.proposal(entered: 195, now: now, earlier: before) == nil)
        #expect(ThresholdEstimate.proposal(entered: 190, now: now, earlier: nil) == nil)
        let lower = ThresholdEstimate.proposal(entered: 230, now: now, earlier: before)
        #expect(lower?.proposed == 215)
        #expect(lower?.isLower == true)
        #expect(ThresholdEstimate.proposal(entered: 218, now: now, earlier: before) == nil)
        let floor = ThresholdEstimate.Current(watts: 150, low: 150, high: 150, floorWatts: 150)
        #expect(ThresholdEstimate.proposal(entered: 230, now: floor, earlier: floor) == nil)
        #expect(ThresholdEstimate.proposal(entered: 140, now: floor, earlier: floor)?.proposed == 150)
    }

    @Test("The LTHR is the entered one, else 89 % of the maximum; the aerobic power is read at 80 % of it")
    func sr_06d79c86_ak_yd6f_heartRates() {
        #expect(ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183, thresholdHeartRate: 165)) == 165)
        #expect(ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183)) == 163)
        #expect(ThresholdEstimate.thresholdHeartRate(PowerProfile(maxHeartRate: 183, thresholdHeartRate: 0)) == 163)
        #expect(ThresholdEstimate.thresholdHeartRate(PowerProfile(thresholdWatts: 190)) == nil)
        #expect(ThresholdEstimate.thresholdHeartRate(nil) == nil)
        #expect(ThresholdEstimate.aerobicHeartRate(thresholdHeartRate: 163) == 130)
    }

    @Test("Over time: a point per ride day once the line stands")
    func sr_8bef63d8_ak_vghv_overTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let points = ThresholdEstimate.series(rides(), thresholdHeartRate: 163, calendar: calendar)
        #expect(points.map(\.date) == [date(38), date(45)])
        let last = try #require(points.last)
        #expect(last.aerobicWatts == 140)
        #expect(last.thresholdWatts == 206)
    }

    // MARK: - Export

    @Test("The export's record carries the estimate and the segments of the last 14 weeks")
    @MainActor
    func sr_8bef63d8_ak_vghv_record() throws {
        let all = rides(noise: 4) + [ride(-60)]
        let current = ThresholdEstimate.current(rides: all, floorWatts: 193, thresholdHeartRate: 163, at: date(60))
        var standing = ThresholdEstimate.Standing(current: current, thresholdHeartRate: 163)
        standing.assumesThresholdHeartRate = true
        standing.aerobicHeartRate = 130
        standing.aerobicWatts = 140
        standing.rides = all
        let record = try #require(InterchangeExport.ThresholdEstimateRecord(standing, now: date(60)))
        #expect(record.watts == 206)
        #expect(record.low == 197)
        #expect(record.high == 215)
        #expect(record.floorWatts == 193)
        #expect(record.heartRateWatts == 206)
        #expect(record.heartRateBand == 9)
        #expect(record.rides == 6)
        #expect(record.thresholdHeartRate == 163)
        #expect(record.thresholdHeartRateAssumed == true)
        #expect(record.aerobicWatts == 140)
        #expect(record.proposedWatts == nil)
        #expect(record.segments?.count == 12)
        #expect(record.segments?.first?.date == date(10))
        #expect(record.carriedFrom == nil)
        #expect(record.thresholdHeartRateSource == nil)

        // Issue #736: a carried estimate names its day, the source of the LTHR, and brings the
        // segments of the whole carry so it can be worked out again.
        standing.current = ThresholdEstimate.current(rides: all, floorWatts: 180, thresholdHeartRate: 162, at: date(115))
        standing.thresholdHeartRateSource = .learned(date(40))
        let carried = try #require(InterchangeExport.ThresholdEstimateRecord(standing, now: date(115)))
        #expect(carried.carriedFrom == date(45))
        #expect(carried.thresholdHeartRateSource == "learned")
        #expect(carried.thresholdHeartRateRide == date(40))
        #expect(carried.segments?.count == 14)
        standing.current = nil
        #expect(InterchangeExport.ThresholdEstimateRecord(standing, now: date(60)) == nil)
    }
}
