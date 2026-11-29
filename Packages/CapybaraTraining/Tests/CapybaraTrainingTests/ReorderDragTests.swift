import Testing
@testable import CapybaraTraining

/// Floating drag math for the hold-and-drag reorder's lifted card (issue #289): `step` is the
/// discrete swap decision `SnapCardStack` already made pre-#289 (now factored out), `visualOffset`
/// is how far the lifted card floats, `nudgeFraction` is how far a neighbor eases toward the slot
/// it would take.
@Suite("ReorderDrag")
struct ReorderDragTests {

    // MARK: - step

    @Test("nil below the threshold")
    func sr_3b77659c_ak_p4sq_stepNilBelowThreshold() {
        #expect(ReorderDrag.step(delta: 50, threshold: 100) == nil)
        #expect(ReorderDrag.step(delta: -50, threshold: 100) == nil)
    }

    @Test("nil exactly at the threshold — strict comparison")
    func sr_3b77659c_ak_p4sq_stepNilAtThreshold() {
        #expect(ReorderDrag.step(delta: 100, threshold: 100) == nil)
        #expect(ReorderDrag.step(delta: -100, threshold: 100) == nil)
    }

    @Test("+1 strictly beyond the threshold downward")
    func sr_3b77659c_ak_p4sq_stepPositiveBeyondThreshold() {
        #expect(ReorderDrag.step(delta: 100.01, threshold: 100) == 1)
    }

    @Test("-1 strictly beyond the threshold upward")
    func sr_3b77659c_ak_p4sq_stepNegativeBeyondThreshold() {
        #expect(ReorderDrag.step(delta: -100.01, threshold: 100) == -1)
    }

    @Test("nil for a zero or negative threshold")
    func sr_3b77659c_ak_p4sq_stepNilForNonPositiveThreshold() {
        #expect(ReorderDrag.step(delta: 50, threshold: 0) == nil)
        #expect(ReorderDrag.step(delta: 50, threshold: -10) == nil)
    }

    // MARK: - visualOffset

    @Test("1:1 below the threshold, positive delta")
    func sr_3b77659c_ak_p4sq_visualOffset1to1Positive() {
        #expect(ReorderDrag.visualOffset(delta: 40, threshold: 100) == 40)
    }

    @Test("1:1 below the threshold, negative delta")
    func sr_3b77659c_ak_p4sq_visualOffset1to1Negative() {
        #expect(ReorderDrag.visualOffset(delta: -40, threshold: 100) == -40)
    }

    @Test("exact value at the threshold")
    func sr_3b77659c_ak_p4sq_visualOffsetExactAtThreshold() {
        #expect(ReorderDrag.visualOffset(delta: 100, threshold: 100) == 100)
        #expect(ReorderDrag.visualOffset(delta: -100, threshold: 100) == -100)
    }

    @Test("damped 0.25× beyond the threshold, positive delta")
    func sr_3b77659c_ak_p4sq_visualOffsetDampedBeyondThresholdPositive() {
        // 100 (1:1 up to threshold) + (180 - 100) * 0.25 = 100 + 20 = 120.
        #expect(ReorderDrag.visualOffset(delta: 180, threshold: 100) == 120)
    }

    @Test("damped 0.25× beyond the threshold, negative delta")
    func sr_3b77659c_ak_p4sq_visualOffsetDampedBeyondThresholdNegative() {
        #expect(ReorderDrag.visualOffset(delta: -180, threshold: 100) == -120)
    }

    @Test("0 for a zero or negative threshold")
    func sr_3b77659c_ak_p4sq_visualOffsetZeroForNonPositiveThreshold() {
        #expect(ReorderDrag.visualOffset(delta: 40, threshold: 0) == 0)
        #expect(ReorderDrag.visualOffset(delta: 40, threshold: -10) == 0)
    }

    // MARK: - nudgeFraction

    @Test("proportional to delta over threshold")
    func sr_3b77659c_ak_p4sq_nudgeFractionProportional() {
        #expect(ReorderDrag.nudgeFraction(delta: 50, threshold: 100) == 0.5)
        #expect(ReorderDrag.nudgeFraction(delta: -50, threshold: 100) == -0.5)
    }

    @Test("clamped at ±1 beyond the threshold")
    func sr_3b77659c_ak_p4sq_nudgeFractionClamped() {
        #expect(ReorderDrag.nudgeFraction(delta: 250, threshold: 100) == 1)
        #expect(ReorderDrag.nudgeFraction(delta: -250, threshold: 100) == -1)
    }

    @Test("0 for a zero or negative threshold")
    func sr_3b77659c_ak_p4sq_nudgeFractionZeroForNonPositiveThreshold() {
        #expect(ReorderDrag.nudgeFraction(delta: 50, threshold: 0) == 0)
        #expect(ReorderDrag.nudgeFraction(delta: 50, threshold: -10) == 0)
    }
}
