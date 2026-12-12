import Testing
import Foundation
@testable import CapybaraTraining

/// The ride screen's card graphs (issue #932): columns over the whole ride, plan steps, scales,
/// the next-segment hint and the cadence spread.
@Suite("RideCardGraph")
struct RideCardGraphTests {

    private func segment(_ seconds: Int, watts: Double?, heartRate: TargetCorridor.Range? = nil) -> RideSegment {
        RideSegment(
            name: "S", seconds: seconds, mode: watts == nil ? .free : .erg,
            power: watts.map { TargetCorridor.Range($0, $0) }, heartRate: heartRate
        )
    }

    // MARK: - Width and columns

    @Test("A planned ride spans its planned total, skips ignored, or the elapsed time if longer")
    func sr_7a5b76e5_ak_xcwq_plannedSpan() {
        #expect(RideCardGraph.plannedSpan(plannedSeconds: 2700, elapsed: 0) == 2700)
        #expect(RideCardGraph.plannedSpan(plannedSeconds: 2700, elapsed: 1300) == 2700)
        #expect(RideCardGraph.plannedSpan(plannedSeconds: 2700, elapsed: 2800) == 2800)
        #expect(RideCardGraph.plannedSpan(plannedSeconds: 0, elapsed: 0) == 1)
    }

    @Test("A free ride spans 30 minutes, then grows to the next full 15 minutes")
    func sr_7a5b76e5_ak_w1hv_freeRideSpan() {
        #expect(RideCardGraph.freeRideSpan(elapsed: 0) == 1800)
        #expect(RideCardGraph.freeRideSpan(elapsed: 1800) == 1800)
        #expect(RideCardGraph.freeRideSpan(elapsed: 1801) == 2700)
        #expect(RideCardGraph.freeRideSpan(elapsed: 2700) == 2700)
        #expect(RideCardGraph.freeRideSpan(elapsed: 2701) == 3600)
    }

    @Test("Columns are 30, 60, 120 or 300 seconds, at most 120 up to six hours")
    func sr_7a5b76e5_ak_ds4q_columnSeconds() {
        #expect(RideCardGraph.columnSeconds(span: 2700) == 30)
        #expect(RideCardGraph.columnSeconds(span: 3600) == 30)
        #expect(RideCardGraph.columnSeconds(span: 3601) == 60)
        #expect(RideCardGraph.columnSeconds(span: 7200) == 60)
        #expect(RideCardGraph.columnSeconds(span: 7201) == 120)
        #expect(RideCardGraph.columnSeconds(span: 14_400) == 120)
        #expect(RideCardGraph.columnSeconds(span: 14_401) == 300)
        for span in stride(from: 1, through: RideSamples.maxSeconds, by: 60) {
            let length = RideCardGraph.columnSeconds(span: span)
            #expect((span + length - 1) / length <= 120)
        }
    }

    @Test("Columns are anchored to the ride clock, and a finished one never changes")
    func sr_7a5b76e5_ak_vcg9_anchoredColumns() {
        var values: [Int?] = Array(repeating: 100, count: 30) + Array(repeating: 200, count: 30)
        values[31] = nil
        let columns = RideCardGraph.columns(values, elapsed: 60, columnSeconds: 30)
        #expect(columns == [100, 200])
        // Ten more seconds: the two finished columns stay, a third partial one starts.
        values += Array(repeating: 300, count: 10)
        let later = RideCardGraph.columns(values, elapsed: 70, columnSeconds: 30)
        #expect(later == [100, 200, 300])
        // A column without any recorded second is empty; nothing before the start.
        #expect(RideCardGraph.columns(Array(repeating: nil, count: 40), elapsed: 40, columnSeconds: 30) == [nil, nil])
        #expect(RideCardGraph.columns(values, elapsed: 0, columnSeconds: 30).isEmpty)
        // Seconds not yet recorded don't count.
        #expect(RideCardGraph.columns([100, 200], elapsed: 31, columnSeconds: 30) == [150, nil])
    }

    // MARK: - Plan steps

    @Test("Plan steps follow the ridden time: a skip ends a segment, later ones follow, empty ones drop out")
    func sr_7a5b76e5_ak_j882_planSteps() {
        let segments = [
            segment(600, watts: 140), segment(0, watts: 300),
            segment(240, watts: 250, heartRate: .init(150, 160)), segment(180, watts: nil)
        ]
        let steps = RideCardGraph.planSteps(
            planned: segments.map(\.seconds), skips: [700], elapsed: 720, changes: [], segments: { _ in segments }
        )
        #expect(steps.map(\.start) == [0, 600, 700])
        #expect(steps.map(\.end) == [600, 700, 880])
        // One-value targets show as ±5 %, like the card.
        #expect(steps[0].power == TargetCorridor.Range(133, 147))
        #expect(steps[1].power == TargetCorridor.Range(237.5, 262.5))
        #expect(steps[1].heartRate == TargetCorridor.Range(150, 160))
        #expect(steps[2].power == nil)
    }

    @Test("A form change or brake step counts only from its own second")
    func sr_7a5b76e5_ak_z6d4_changesFromTheirSecond() {
        let written = [segment(600, watts: 200), segment(600, watts: 200)]
        let change = RideFormChange(segment: 0, second: 300, percent: 10)
        let steps = RideCardGraph.planSteps(
            planned: [600, 600], skips: [], elapsed: 400, changes: [change],
            segments: { RideFormChange.apply($0, to: written) }
        )
        #expect(steps.map(\.start) == [0, 300, 600])
        #expect(steps[0].power == TargetCorridor.Range(200, 200).displayed(for: .power))
        #expect(steps[1].power == TargetCorridor.Range(220, 220).displayed(for: .power))
        #expect(steps[2].power == TargetCorridor.Range(220, 220).displayed(for: .power))
        // A brake step in segment 1 leaves segment 0 and the first part of segment 1 alone.
        let brake = RideFormChange(segment: 1, second: 900, percent: 0, watts: -10)
        let braked = RideCardGraph.planSteps(
            planned: [600, 600], skips: [], elapsed: 950, changes: [brake],
            segments: { RideFormChange.apply($0, to: written) }
        )
        #expect(braked.map(\.start) == [0, 600, 900])
        #expect(braked[1].power == TargetCorridor.Range(200, 200).displayed(for: .power))
        #expect(braked[2].power == TargetCorridor.Range(190, 190).displayed(for: .power))
    }

    @Test("Only a column wholly inside one step with a target, and off it, is dimmed")
    func sr_7a5b76e5_ak_nymq_dimming() {
        let steps = [
            RideCardGraph.Step(start: 0, end: 90, power: .init(190, 210), heartRate: nil),
            RideCardGraph.Step(start: 90, end: 180, power: nil, heartRate: nil)
        ]
        func dimmed(_ index: Int, _ mean: Double) -> Bool {
            RideCardGraph.isDimmed(column: index, mean: mean, columnSeconds: 30, steps: steps, metric: .power)
        }
        #expect(dimmed(0, 150))
        #expect(!dimmed(0, 200))
        #expect(!dimmed(3, 150)) // no target
        // A 60-s column across the boundary at 90 s.
        #expect(!RideCardGraph.isDimmed(column: 1, mean: 150, columnSeconds: 60, steps: steps, metric: .power))
        #expect(!RideCardGraph.isDimmed(column: 0, mean: 150, columnSeconds: 30, steps: steps, metric: .heartRate))
    }

    @Test("A free ride's ERG periods are steps with ±5 %, Free periods have no target")
    func sr_7a5b76e5_ak_bv1x_freeRideSteps() {
        var settings = FreeRide.Settings(start: .init(mode: .erg, ergWatts: 200, resistancePercent: 20))
        settings.changes = [
            .init(elapsed: 120, setting: .init(mode: .free, ergWatts: 200, resistancePercent: 30)),
            .init(elapsed: 300, setting: .init(mode: .erg, ergWatts: 60, resistancePercent: 30))
        ]
        let steps = RideCardGraph.freeRideSteps(settings, elapsed: 400)
        #expect(steps.map(\.start) == [0, 120, 300])
        #expect(steps.map(\.end) == [120, 300, 400])
        #expect(steps[0].power == TargetCorridor.Range(190, 210))
        #expect(steps[1].power == nil)
        #expect(steps[2].power == TargetCorridor.Range(55, 65)) // at least ±5 W
        // A change still ahead of the elapsed time isn't drawn yet.
        #expect(RideCardGraph.freeRideSteps(settings, elapsed: 100).count == 1)
    }

    // MARK: - Scales

    @Test("The power scale runs from 0 to the highest target or column × 1.1, up to the next 50 W")
    func sr_7a5b76e5_ak_zs3c_powerScale() {
        let written = [segment(600, watts: 250)]
        // 262.5 × 1.1 = 288.75 → 300.
        #expect(RideCardGraph.powerScale(writtenPlan: written, steps: [], finishedColumns: [200]) == 0...300)
        // A cut step below the written plan doesn't shrink it; a column above widens it.
        let cut = [RideCardGraph.Step(start: 0, end: 600, power: .init(200, 220), heartRate: nil)]
        #expect(RideCardGraph.powerScale(writtenPlan: written, steps: cut, finishedColumns: []) == 0...300)
        #expect(RideCardGraph.powerScale(writtenPlan: written, steps: cut, finishedColumns: [320]) == 0...400)
        // Without anything, 100 W × 1.1 → 150.
        #expect(RideCardGraph.powerScale(writtenPlan: [], steps: [], finishedColumns: [nil]) == 0...150)
    }

    @Test("The heart-rate scale is the zone scale widened by every planned target, else 60 to 180+")
    func sr_7a5b76e5_ak_x9wg_heartRateScale() throws {
        let zones = TrainingZones.zones(.heartRate, reference: 190)
        let fixed = try #require(TrainingZones.heartRateScale(zones: zones))
        #expect(RideCardGraph.heartRateScale(zones: zones, targets: [], columns: [150]) == fixed)
        let widened = RideCardGraph.heartRateScale(
            zones: zones, targets: [.init(80, 100), .init(150, 205)], columns: []
        )
        #expect(widened == 80...205)
        #expect(RideCardGraph.heartRateScale(zones: [], targets: [], columns: [150]) == 60...180)
        #expect(RideCardGraph.heartRateScale(zones: [], targets: [], columns: [183]) == 60...200)
        // Without zones the planned targets still widen it.
        #expect(RideCardGraph.heartRateScale(zones: [], targets: [.init(50, 192)], columns: []) == 50...200)
    }

    // MARK: - Next segment

    @Test("The hint names the time to the next segment and its power, none at the end or without power")
    func sr_7a5b76e5_ak_g9fg_nextSegment() {
        let segments = [
            segment(600, watts: 140), segment(0, watts: 999), segment(240, watts: 250), segment(180, watts: nil)
        ]
        let planned = segments.map(\.seconds)
        let early = RideTimeline.position(planned: planned, skips: [], at: 451.5)
        #expect(RideCardGraph.nextSegment(segments, position: early)
            == .init(seconds: 149, power: TargetCorridor.Range(237.5, 262.5), planned: .init(250, 250)))
        let beforeFree = RideTimeline.position(planned: planned, skips: [], at: 700)
        #expect(RideCardGraph.nextSegment(segments, position: beforeFree) == nil)
        let last = RideTimeline.position(planned: [600], skips: [], at: 100)
        #expect(RideCardGraph.nextSegment([segment(600, watts: 140)], position: last) == nil)
        let done = RideTimeline.position(planned: planned, skips: [], at: 2000)
        #expect(RideCardGraph.nextSegment(segments, position: done) == nil)
    }

    // MARK: - Cadence spread

    @Test("The spread counts every cadence above 0 since the segment started, one column per rpm")
    func sr_b9eaefaa_ak_tpy8_countsTheSegment() {
        let values: [Int?] = [70, 70, 88, 0, nil, 88, 90]
        let spread = RideCardGraph.cadenceSpread(values, window: 2..<7, anchor: 2, target: .init(85, 95))
        #expect(spread.lower == 75)
        #expect(spread.upper == 105)
        #expect(spread.counts.reduce(0, +) == 3)
        #expect(spread.counts[88 - 75] == 2)
        #expect(spread.counts[90 - 75] == 1)
        #expect(spread.peak == 2)
    }

    @Test("With a target the range is 10 rpm either side, and outliers count at the edge")
    func sr_b9eaefaa_ak_x16f_targetRange() {
        let spread = RideCardGraph.cadenceSpread([40, 120, 90], window: 0..<3, anchor: 0, target: .init(85, 95))
        #expect(spread.lower == 75)
        #expect(spread.counts.count == 31)
        #expect(spread.counts.first == 1)
        #expect(spread.counts.last == 1)
    }

    @Test("Without a target the range is 90 ± 15, then fixed on the median of the first 60 seconds")
    func sr_b9eaefaa_ak_rp3x_noTargetRange() {
        let short: [Int?] = Array(repeating: 70, count: 59)
        #expect(RideCardGraph.cadenceSpread(short, window: 0..<59, anchor: 0, target: nil).lower == 75)
        // Median 72 → 70; later seconds don't move it.
        let values: [Int?] = Array(repeating: 72, count: 60) + Array(repeating: 100, count: 300)
        let spread = RideCardGraph.cadenceSpread(values, window: 0..<360, anchor: 0, target: nil)
        #expect(spread.lower == 55)
        #expect(spread.upper == 85)
        #expect(spread.share == nil)
        #expect(spread.counts.last == 300)
        // A sliding window (a free ride) keeps the centre of the first 60 seconds from the anchor.
        let slid = RideCardGraph.cadenceSpread(values, window: 200..<360, anchor: 0, target: nil)
        #expect(slid.lower == 55)
    }

    @Test("The share is the whole percent inside the target, none without target or seconds")
    func sr_b9eaefaa_ak_n5gh_share() {
        let values: [Int?] = [80, 86, 90, 95, 96, 91]
        #expect(RideCardGraph.cadenceSpread(values, window: 0..<6, anchor: 0, target: .init(85, 95)).share == 67)
        #expect(RideCardGraph.cadenceSpread([0, nil], window: 0..<2, anchor: 0, target: .init(85, 95)).share == nil)
        #expect(RideCardGraph.cadenceSpread(values, window: 0..<6, anchor: 0, target: nil).share == nil)
        // An empty or out-of-range window counts nothing.
        let empty = RideCardGraph.cadenceSpread(values, window: 10..<20, anchor: 0, target: .init(85, 95))
        #expect(empty.counts.allSatisfy { $0 == 0 })
    }

    @Test("A free ride's spread counts the last 600 seconds against the target set now")
    func sr_b9eaefaa_ak_tzm6_freeRideWindow() {
        #expect(RideCardGraph.freeRideSpreadWindow(elapsed: 300) == 0..<300)
        #expect(RideCardGraph.freeRideSpreadWindow(elapsed: 1000) == 400..<1000)
        let values: [Int?] = Array(repeating: 60, count: 400) + Array(repeating: 90, count: 600)
        let spread = RideCardGraph.cadenceSpread(
            values, window: RideCardGraph.freeRideSpreadWindow(elapsed: 1000), anchor: 0, target: .init(85, 95)
        )
        #expect(spread.share == 100)
        #expect(spread.counts.reduce(0, +) == 600)
    }
}
