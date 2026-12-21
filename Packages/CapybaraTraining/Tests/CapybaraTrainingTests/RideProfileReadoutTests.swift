import Testing
@testable import CapybaraTraining

/// Reading a ride's profile chart (issue #989, SR-b55020).
@Suite("RideProfileReadout")
struct RideProfileReadoutTests {

    // Three bars on 110 pt with 5 pt gaps: 100 pt to share as 1 : 2 : 2, so the bars span
    // 0–20, 25–65 and 70–110.
    private let widths = [1.0, 2, 2]

    private func index(_ x: Double) -> Int? {
        RideProfileReadout.segmentIndex(atX: x, widths: widths, totalWidth: 110, spacing: 5)
    }

    @Test("The finger picks the bar under it, the nearer one in a gap, the first or last outside")
    func sr_b55020_ak_rg7t_segmentUnderTheFinger() {
        // On a bar, its edges included.
        #expect(index(0) == 0)
        #expect(index(10) == 0)
        #expect(index(20) == 0)
        #expect(index(40) == 1)
        #expect(index(65) == 1)
        #expect(index(90) == 2)
        // In a gap: the nearer bar, the earlier one on a tie.
        #expect(index(21) == 0)
        #expect(index(24) == 1)
        #expect(index(22.5) == 0)
        #expect(index(67.5) == 1)
        #expect(index(68) == 2)
        // Outside the strip.
        #expect(index(-30) == 0)
        #expect(index(500) == 2)
        // Shares that don't add up to 1 are scaled; nothing to pick without bars or room.
        #expect(RideProfileReadout.segmentIndex(atX: 40, widths: [0.1, 0.2, 0.2], totalWidth: 110, spacing: 5) == 1)
        #expect(RideProfileReadout.segmentIndex(atX: 10, widths: [], totalWidth: 110, spacing: 5) == nil)
        #expect(RideProfileReadout.segmentIndex(atX: 10, widths: widths, totalWidth: 0, spacing: 5) == nil)
        // The readout's rule stands at the picked bar's centre.
        #expect(RideProfileReadout.centers(widths: widths, totalWidth: 110, spacing: 5) == [10, 45, 90])
    }

    @Test("A tap keeps a segment shown, the same tap hides it, another tap switches")
    func sr_b55020_ak_qn6w_tapKeepsASegment() {
        var selection = RideProfileReadout.Selection()
        #expect(selection.shown == nil)
        selection.tap(2)
        #expect(selection.shown == 2)
        selection.tap(4)
        #expect(selection.shown == 4)
        selection.tap(4)
        #expect(selection.shown == nil)
        // A slow tap, the finger held on one segment, counts as a tap too.
        var slow = RideProfileReadout.Selection(kept: 3)
        slow.drag(to: 5)
        slow.drag(to: 5)
        #expect(slow.shown == 5)
        slow.endDrag()
        #expect(slow.shown == 5)
        slow.drag(to: 5)
        slow.endDrag()
        #expect(slow.shown == nil)
        // VoiceOver steps through the segments the same way, within the ride.
        selection.step(by: 1, count: 3)
        #expect(selection.shown == 0)
        selection.step(by: 1, count: 3)
        selection.step(by: 1, count: 3)
        selection.step(by: 1, count: 3)
        #expect(selection.shown == 2)
        var fromNothing = RideProfileReadout.Selection()
        fromNothing.step(by: -1, count: 3)
        #expect(fromNothing.shown == 2)
    }

    @Test("Moving the held finger shows the segment under it and nothing once it lifts")
    func sr_b55020_ak_sgrx_dragShowsWhileTouching() {
        var selection = RideProfileReadout.Selection(kept: 1)
        selection.drag(to: 3)
        #expect(selection.shown == 3)
        selection.drag(to: 4)
        #expect(selection.shown == 4)
        selection.endDrag()
        #expect(selection.shown == nil)
        #expect(selection.kept == nil)
        // Moving back to where it went down still counts as moving.
        selection.drag(to: 2)
        selection.drag(to: 3)
        selection.drag(to: 2)
        selection.endDrag()
        #expect(selection.shown == nil)
        // A touch the page takes over to scroll leaves the kept segment as it was.
        var scrolled = RideProfileReadout.Selection(kept: 1)
        scrolled.drag(to: 4)
        #expect(scrolled.shown == 4)
        scrolled.cancelDrag()
        #expect(scrolled.shown == 1)
    }

    @Test("A shown segment starts after the durations before it and ends after its own")
    func sr_b55020_ak_jjcr_timeInTheRide() {
        let seconds = [300, 30, 15, 600]
        #expect(RideProfileReadout.timeRange(of: 0, seconds: seconds) == 0...300)
        #expect(RideProfileReadout.timeRange(of: 2, seconds: seconds) == 330...345)
        #expect(RideProfileReadout.timeRange(of: 3, seconds: seconds) == 345...945)
        #expect(RideProfileReadout.timeRange(of: 1, seconds: [60, -5, 10]) == 60...60)
        #expect(RideProfileReadout.timeRange(of: 4, seconds: seconds) == nil)
    }
}
