import Testing
import Foundation
@testable import CapybaraTraining

/// Issues #481 and #836: the ride screen's calmer display — a five-second mean for power and a
/// three-second one otherwise, a tolerance band around a one-value power target, the heart rate
/// on a fixed zone scale, and the graph line as a five-point mean.
@Suite("RideCalmDisplay")
struct RideCalmDisplayTests {

    @Test("Power averages the last five seconds of the shown source, cadence the last three")
    func sr_9d61dc2a_ak_gb4h_averageOverReadings() {
        var readings = RideLiveReadings()
        for (time, watts) in [(0.0, 200.0), (0.5, 260), (1.0, 220), (1.5, 280), (2.0, 240)] {
            readings.record(watts, metric: .power, source: .pedals, at: time)
            readings.record(watts / 2, metric: .cadence, source: .pedals, at: time)
        }
        #expect(readings.current(.power, at: 2) == .init(value: 240, source: .pedals))
        #expect(readings.average(.power, at: 2) == .init(value: 240, source: .pedals))
        // At 3.6 s power still covers all five readings, cadence only those from 0.6 s on.
        #expect(readings.average(.power, at: 3.6)?.value == 240)
        #expect(readings.average(.cadence, at: 3.6)?.value == 370.0 / 3)
        // At 5.6 s the power readings before 0.6 s have left the window: 220, 280, 240.
        readings.record(240, metric: .power, source: .pedals, at: 5.5)
        #expect(readings.average(.power, at: 5.6)?.value == 980.0 / 4)
        // A source falling back only averages its own readings.
        var fallback = RideLiveReadings()
        fallback.record(300, metric: .power, source: .pedals, at: 0)
        fallback.record(150, metric: .power, source: .trainer, at: 4)
        #expect(fallback.average(.power, at: 5.5) == .init(value: 150, source: .trainer))
        fallback.clear(.trainer)
        #expect(fallback.average(.power, at: 5.5) == nil)
        #expect(RideLiveReadings.averageWindow(for: .power) == 5)
        #expect(RideLiveReadings.averageWindow(for: .cadence) == 3)
        #expect(RideLiveReadings.averageWindow(for: .heartRate) == 3)
    }

    @Test("The fusion forwards the average")
    func sr_9d61dc2a_ak_gb4h_fusionAverage() {
        let strap = UUID()
        var fusion = RideSensorFusion()
        fusion.ingest(.heartRate(.init(beatsPerMinute: 140)), from: strap, role: .heartRate, at: 0)
        fusion.ingest(.heartRate(.init(beatsPerMinute: 146)), from: strap, role: .heartRate, at: 1)
        #expect(fusion.average(.heartRate, at: 1.5) == .init(value: 143, source: .strap))
    }

    @Test("A tracker fed averaged values can turn its own smoothing off")
    func sr_9d61dc2a_ak_gb4h_trackerWithoutSmoothing() {
        let start = Date(timeIntervalSince1970: 0)
        var tracker = CorridorTracker(metric: .power, range: .init(250, 270), smoothingWindow: 0)
        tracker.record(200, at: start)
        tracker.record(300, at: start.addingTimeInterval(1))
        #expect(tracker.displayedValue == 300)
        var smoothing = CorridorTracker(metric: .power, range: .init(250, 270))
        smoothing.record(200, at: start)
        smoothing.record(300, at: start.addingTimeInterval(1))
        #expect(smoothing.displayedValue == 250)
    }

    @Test("A power target planned as one value becomes a band of ±5 %, at least ±5 W")
    func sr_9d61dc2a_ak_z9fg_pointTargetTolerance() {
        let point = TargetCorridor.Range(140, 140).displayed(for: .power)
        #expect(point == TargetCorridor.Range(133, 147))
        // Below 100 W the ±5 W minimum applies, and the band never goes below zero.
        #expect(TargetCorridor.Range(60, 60).displayed(for: .power) == TargetCorridor.Range(55, 65))
        #expect(TargetCorridor.Range(0, 0).displayed(for: .power) == TargetCorridor.Range(0, 5))
        // A planned range and the other metrics stay as planned.
        #expect(TargetCorridor.Range(250, 270).displayed(for: .power) == TargetCorridor.Range(250, 270))
        #expect(TargetCorridor.Range(90, 90).displayed(for: .cadence) == TargetCorridor.Range(90, 90))
        #expect(TargetCorridor.Range(150, 150).displayed(for: .heartRate) == TargetCorridor.Range(150, 150))
        // The in-target state uses the band: 146 W counts as on target for a 140 W plan.
        var tracker = CorridorTracker(metric: .power, range: point, smoothingWindow: 0)
        tracker.record(146, at: Date(timeIntervalSince1970: 0))
        #expect(tracker.state == .inTarget)
        tracker = CorridorTracker(metric: .power, range: point, smoothingWindow: 0)
        tracker.record(148, at: Date(timeIntervalSince1970: 0))
        #expect(tracker.state == .above)
    }

    @Test("The heart rate's scale is fixed by its zones and widens for a planned target")
    func sr_9d61dc2a_ak_s68k_fixedHeartRateScale() throws {
        var profile = PowerProfile()
        profile.thresholdWatts = 250
        profile.maxHeartRate = 190
        // From the maximum heart rate: zone 2 starts at 114, the top zone at 171.
        let zones = TrainingZones.heartRateZones(profile: profile)
        let scale = try #require(TrainingZones.heartRateScale(zones: zones))
        #expect(abs(scale.lowerBound - 96.9) < 1e-9)
        #expect(abs(scale.upperBound - 188.1) < 1e-9)
        // A target inside keeps the scale; one reaching outside widens it.
        #expect(TrainingZones.heartRateScale(zones: zones, target: .init(130, 150)) == scale)
        let widened = try #require(TrainingZones.heartRateScale(zones: zones, target: .init(90, 195)))
        #expect(widened == 90...195)
        // Without zones there is no fixed scale.
        #expect(TrainingZones.heartRateScale(zones: []) == nil)
        profile.maxHeartRate = nil
        #expect(TrainingZones.heartRateScale(zones: TrainingZones.heartRateZones(profile: profile)) == nil)
    }

    @Test("The graph line is a five-point mean that keeps its gaps")
    func sr_9d61dc2a_ak_mwg7_smoothedLine() {
        let points: [Double?] = [100, 130, 100, 160, nil, 200, 210, nil]
        let smoothed = RideMetricHistory.smoothed(points)
        #expect(smoothed[0] == 110)
        #expect(smoothed[1] == 122.5)
        #expect(smoothed[2] == 122.5)
        #expect(smoothed[3] == 130)
        #expect(smoothed[4] == nil)
        #expect(smoothed[5] == 205)
        #expect(smoothed[6] == 205)
        #expect(smoothed[7] == nil)
        #expect(RideMetricHistory.smoothed([nil, 120, nil]) == [nil, 120, nil])
    }
}
