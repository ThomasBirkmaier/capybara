import Testing
@testable import CapybaraTraining

/// `TrainingSessionModel.steppedWeight` — the plate-grid stepper. An exact off-grid weight
/// (typed via the keypad) must snap onto the grid in the swipe direction; on-grid values keep
/// moving by whole steps.
@Suite("Stepped weight")
struct SteppedWeightTests {

    @Test("Off-grid value snaps to the next grid point in the swipe direction")
    func sr_cb13556d_ak_q9gz_offGridSnaps() {
        // 10 kg planned, 10.75 typed, 2.5 kg step → up lands on 12.5, down on 10.
        #expect(TrainingSessionModel.steppedWeight(from: 10.75, delta: 1, stepKg: 2.5) == 12.5)
        #expect(TrainingSessionModel.steppedWeight(from: 10.75, delta: -1, stepKg: 2.5) == 10)
    }

    @Test("On-grid value moves by whole steps, unchanged")
    func sr_cb13556d_ak_q9gz_onGridWholeSteps() {
        #expect(TrainingSessionModel.steppedWeight(from: 10, delta: 1, stepKg: 2.5) == 12.5)
        #expect(TrainingSessionModel.steppedWeight(from: 10, delta: -1, stepKg: 2.5) == 7.5)
        #expect(TrainingSessionModel.steppedWeight(from: 100, delta: 2, stepKg: 2.5) == 105)
    }

    @Test("A multi-step swipe snaps once, then counts full steps from the grid")
    func sr_cb13556d_ak_q9gz_multiStepFromOffGrid() {
        #expect(TrainingSessionModel.steppedWeight(from: 10.75, delta: 2, stepKg: 2.5) == 15)
        #expect(TrainingSessionModel.steppedWeight(from: 10.75, delta: -2, stepKg: 2.5) == 7.5)
    }

    @Test("Never drops below zero")
    func sr_cb13556d_ak_q9gz_clampedAtZero() {
        #expect(TrainingSessionModel.steppedWeight(from: 1.25, delta: -1, stepKg: 2.5) == 0)
        #expect(TrainingSessionModel.steppedWeight(from: 0, delta: -1, stepKg: 2.5) == 0)
    }

    @Test("Zero delta leaves the exact value untouched (no stray snap)")
    func sr_cb13556d_ak_q9gz_zeroDeltaNoOp() {
        #expect(TrainingSessionModel.steppedWeight(from: 10.75, delta: 0, stepKg: 2.5) == 10.75)
    }

    @Test("An lb-derived kg step (5 lb = 2.26796185 kg) keeps the grid on multiples of that step")
    func sr_cb13556d_ak_q9gz_lbDerivedStepStaysOnGrid() {
        let step = UnitSystem.lb.toKg(5) // 2.26796185 kg
        #expect(abs(step - 2.26796185) < 0.00000001)

        let stepped = TrainingSessionModel.steppedWeight(from: 0, delta: 1, stepKg: step)
        #expect(abs(stepped - step) < 0.0000001)

        let twoSteps = TrainingSessionModel.steppedWeight(from: 0, delta: 2, stepKg: step)
        #expect(abs(twoSteps - step * 2) < 0.0000001)

        // Off-grid value snaps onto a multiple of the lb-derived step, same rule as the kg grid.
        let offGrid = step * 3 + 0.4
        let snappedUp = TrainingSessionModel.steppedWeight(from: offGrid, delta: 1, stepKg: step)
        #expect(abs(snappedUp - step * 4) < 0.0000001)
    }
}
