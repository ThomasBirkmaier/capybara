import Testing
import Foundation
@testable import CapybaraTraining

/// `TargetCorridor` scale geometry and `CorridorTracker` smoothing + hysteresis (issue #447).
@Suite("TargetCorridor")
struct TargetCorridorTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - Range & scale

    @Test("Range normalises an inverted pair")
    func sr_9d61dc2a_ak_pj37_rangeNormalises() {
        let range = TargetCorridor.Range(270, 250)
        #expect(range.lower == 250)
        #expect(range.upper == 270)
        #expect(range.contains(250))
        #expect(range.contains(270))
        #expect(!range.contains(271))
    }

    @Test("Scale pads the band by twice its span on each side, band centred")
    func sr_9d61dc2a_ak_pj37_scalePadsBand() {
        let range = TargetCorridor.Range(250, 270)
        let scale = TargetCorridor.Scale(range: range, metric: .power)
        #expect(scale.minimum == 210)
        #expect(scale.maximum == 310)
        let band = scale.band(for: range)
        #expect(abs(band.start - 0.4) < 1e-9)
        #expect(abs(band.width - 0.2) < 1e-9)
    }

    @Test("A band narrower than the metric minimum is widened around its centre")
    func sr_9d61dc2a_ak_pj37_scaleMinimumSpan() {
        let range = TargetCorridor.Range(90, 92)
        let scale = TargetCorridor.Scale(range: range, metric: .cadence)
        // span 4 → half width 2 + 8 = 10 around centre 91
        #expect(scale.minimum == 81)
        #expect(scale.maximum == 101)
    }

    @Test("Scale never goes below zero and keeps its width")
    func sr_9d61dc2a_ak_pj37_scaleClampsAtZero() {
        let range = TargetCorridor.Range(10, 20)
        let scale = TargetCorridor.Scale(range: range, metric: .power)
        #expect(scale.minimum == 0)
        #expect(scale.maximum == 50)
    }

    @Test("Out-of-scale values pin the marker to the edge")
    func sr_9d61dc2a_ak_pj37_fractionClamps() {
        let scale = TargetCorridor.Scale(range: .init(250, 270), metric: .power)
        #expect(scale.fraction(of: 0) == 0)
        #expect(scale.fraction(of: 1000) == 1)
        #expect(abs(scale.fraction(of: 260) - 0.5) < 1e-9)
    }

    // MARK: - Tracker

    @Test("No reading yet means no signal")
    func sr_9d61dc2a_ak_p0pc_startsWithoutSignal() {
        var tracker = CorridorTracker(metric: .power, range: .init(250, 270))
        tracker.record(nil, at: at(0))
        #expect(tracker.state == .noSignal)
        #expect(tracker.displayedValue == nil)
    }

    @Test("First reading shows its state immediately")
    func sr_9d61dc2a_ak_p0pc_firstReadingImmediate() {
        var tracker = CorridorTracker(metric: .power, range: .init(250, 270))
        tracker.record(200, at: at(0))
        #expect(tracker.state == .below)
        #expect(tracker.displayedValue == 200)
    }

    @Test("Power is the rolling mean over three seconds")
    func sr_9d61dc2a_ak_gb4h_rollingMean() {
        var tracker = CorridorTracker(metric: .power, range: .init(250, 270))
        tracker.record(250, at: at(0))
        tracker.record(260, at: at(1))
        tracker.record(270, at: at(2))
        #expect(tracker.displayedValue == 260)
        tracker.record(280, at: at(4)) // window [1, 4]: the 250 at t0 drops out
        #expect(tracker.displayedValue == Double(260 + 270 + 280) / 3)
    }

    @Test("Heart rate is not smoothed")
    func sr_9d61dc2a_ak_gb4h_heartRateUnsmoothed() {
        var tracker = CorridorTracker(metric: .heartRate, range: .init(150, 165))
        tracker.record(140, at: at(0))
        tracker.record(158, at: at(1))
        #expect(tracker.displayedValue == 158)
        tracker.record(nil, at: at(2))
        #expect(tracker.displayedValue == 158)
    }

    @Test("A short excursion out of the band does not change the state")
    func sr_9d61dc2a_ak_p0pc_hysteresisHoldsShortExcursion() {
        var tracker = CorridorTracker(metric: .heartRate, range: .init(150, 165))
        tracker.record(158, at: at(0))
        #expect(tracker.state == .inTarget)
        tracker.record(170, at: at(1))
        tracker.record(170, at: at(2))
        #expect(tracker.state == .inTarget)
        tracker.record(160, at: at(3))
        tracker.record(170, at: at(4))
        tracker.record(170, at: at(6))
        #expect(tracker.state == .inTarget) // only 2 s above since t4
    }

    @Test("Staying out of the band for the hysteresis switches the state")
    func sr_9d61dc2a_ak_p0pc_hysteresisSwitchesAfterDelay() {
        var tracker = CorridorTracker(metric: .heartRate, range: .init(150, 165))
        tracker.record(158, at: at(0))
        tracker.record(170, at: at(1))
        tracker.record(170, at: at(3))
        #expect(tracker.state == .inTarget)
        tracker.record(170, at: at(4))
        #expect(tracker.state == .above)
    }

    @Test("A sensor silent for longer than the timeout reads as no signal")
    func sr_9d61dc2a_ak_p0pc_signalTimeout() {
        var tracker = CorridorTracker(metric: .cadence, range: .init(88, 95))
        tracker.record(90, at: at(0))
        tracker.record(nil, at: at(4))
        #expect(tracker.state == .inTarget)
        #expect(tracker.displayedValue == 90)
        tracker.record(nil, at: at(6))
        #expect(tracker.state == .noSignal)
        #expect(tracker.displayedValue == nil)
    }

    @Test("Without a planned range the tracker reports no target but still a value")
    func sr_9d61dc2a_ak_p0pc_noTarget() {
        var tracker = CorridorTracker(metric: .cadence, range: nil)
        tracker.record(84, at: at(0))
        #expect(tracker.state == .noTarget)
        #expect(tracker.displayedValue == 84)
    }

    @Test("After lost signal the first new reading shows immediately")
    func sr_9d61dc2a_ak_p0pc_recoversImmediately() {
        var tracker = CorridorTracker(metric: .heartRate, range: .init(150, 165))
        tracker.record(158, at: at(0))
        tracker.record(nil, at: at(10))
        #expect(tracker.state == .noSignal)
        tracker.record(140, at: at(11))
        #expect(tracker.state == .below)
    }
}
