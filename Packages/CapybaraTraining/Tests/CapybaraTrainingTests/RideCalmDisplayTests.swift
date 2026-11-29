import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #481: the ride screen's calmer display — a three-second mean over every reading, a
/// heart-rate frame fixed by the segment's power zone, and the graph line as a three-point mean.
@Suite("RideCalmDisplay")
struct RideCalmDisplayTests {

    @Test("The average covers every reading of the shown source in the last three seconds")
    func sr_9d61dc2a_ak_gb4h_averageOverReadings() {
        var readings = RideLiveReadings()
        for (time, watts) in [(0.0, 200.0), (0.5, 260), (1.0, 220), (1.5, 280), (2.0, 240)] {
            readings.record(watts, metric: .power, source: .pedals, at: time)
        }
        #expect(readings.current(.power, at: 2) == .init(value: 240, source: .pedals))
        #expect(readings.average(.power, at: 2) == .init(value: 240, source: .pedals))
        // At 3.6 s the readings before 0.6 s have left the window: 220, 280, 240.
        #expect(readings.average(.power, at: 3.6)?.value == 740.0 / 3)
        // A source falling back only averages its own readings.
        readings.record(150, metric: .power, source: .trainer, at: 4)
        #expect(readings.average(.power, at: 5.5) == .init(value: 150, source: .trainer))
        readings.clear(.trainer)
        #expect(readings.average(.power, at: 5.5) == nil)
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

    @Test("The heart-rate frame follows the power target's zone, not the pulse")
    func sr_9d61dc2a_ak_gb4h_heartRateFrame() throws {
        var profile = PowerProfile()
        profile.thresholdWatts = 250
        profile.maxHeartRate = 190
        // 150–170 W: midpoint 160 W = 64 % FTP, power Z2 → heart-rate Z2 (60–70 % of 190).
        let endurance = try #require(TrainingZones.heartRateFrame(power: .init(150, 170), profile: profile))
        #expect(endurance.number == 2)
        #expect(endurance.lower == 114)
        #expect(endurance.upper == 133)
        // 330 W = 132 % FTP, power Z6 → the top heart-rate zone.
        #expect(TrainingZones.heartRateFrame(power: .init(320, 340), profile: profile)?.number == 5)
        #expect(TrainingZones.heartRateFrame(power: nil, profile: profile) == nil)
        profile.maxHeartRate = nil
        #expect(TrainingZones.heartRateFrame(power: .init(150, 170), profile: profile) == nil)
    }

    @Test("The graph line is a three-point mean that keeps its gaps")
    func sr_9d61dc2a_ak_mwg7_smoothedLine() {
        let points: [Double?] = [100, 130, 100, nil, 200, 210, nil]
        let smoothed = RideMetricHistory.smoothed(points)
        #expect(smoothed[0] == 115)
        #expect(smoothed[1] == 110)
        #expect(smoothed[2] == 115)
        #expect(smoothed[3] == nil)
        #expect(smoothed[4] == 205)
        #expect(smoothed[5] == 205)
        #expect(smoothed[6] == nil)
        #expect(RideMetricHistory.smoothed([nil, 120, nil]) == [nil, 120, nil])
    }
}
