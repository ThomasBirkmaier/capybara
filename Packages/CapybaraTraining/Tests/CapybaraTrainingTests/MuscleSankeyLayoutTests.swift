import Testing
import CoreGraphics
@testable import CapybaraTraining

/// `MuscleSankeyLayout`: the pure geometry behind the exercise editor's muscle-distribution
/// sankey (issue #324's extraction — `Color`/`Path`/the shell's `MuscleLoad` stay in
/// `CapybaraIOS/Settings/MuscleSankeyView.swift`; this pins only the numbers).
@Suite("MuscleSankeyLayout")
struct MuscleSankeyLayoutTests {

    private let size = CGSize(width: 300, height: 400)
    private let metrics = MuscleSankeyLayout.Metrics(sourceHeight: 104, slotHeight: 44)

    @Test("source bands tile the source edge exactly for a skewed 95/5 input")
    func sr_124275e2_ak_bqyw_sourceBandsTileSourceEdgeForSkewedInput() {
        let layout = MuscleSankeyLayout(percents: [95, 5], size: size, metrics: metrics)
        let ribbons = layout.ribbons
        #expect(ribbons.count == 2)

        // Each band's thickness is exactly sourceHeight * percent / total.
        #expect(ribbons[0].sourceThickness == metrics.sourceHeight * 95 / 100)
        #expect(ribbons[1].sourceThickness == metrics.sourceHeight * 5 / 100)

        // cursorY strictly advances and bands don't overlap: each band starts exactly where the
        // previous one ended.
        #expect(ribbons[0].sourceTop == layout.sourceFrame.minY)
        #expect(ribbons[1].sourceTop == ribbons[0].sourceTop + ribbons[0].sourceThickness)
        #expect(ribbons[1].sourceTop > ribbons[0].sourceTop)

        // The bands sum to the full source height (within a float epsilon).
        let total = ribbons[0].sourceThickness + ribbons[1].sourceThickness
        #expect(abs(total - metrics.sourceHeight) < 0.0001)
    }

    @Test("targetThickness floors at 4 for a hair-thin band")
    func sr_124275e2_ak_bqyw_targetThicknessFloors() {
        // 1% of a sourceHeight of 100 -> a 1pt-thick source band, well under the 4pt floor.
        let flatMetrics = MuscleSankeyLayout.Metrics(sourceHeight: 100, slotHeight: 20)
        let layout = MuscleSankeyLayout(percents: [97, 2, 1], size: size, metrics: flatMetrics)
        #expect(layout.ribbons[2].sourceThickness < 4)
        #expect(layout.ribbons[2].targetThickness == 4)
    }

    @Test("targetThickness caps at 18 for a fat band")
    func sr_124275e2_ak_bqyw_targetThicknessCaps() {
        // 90% of a sourceHeight of 100 -> a 90pt-thick source band, well over the 18pt cap.
        let flatMetrics = MuscleSankeyLayout.Metrics(sourceHeight: 100, slotHeight: 20)
        let layout = MuscleSankeyLayout(percents: [90, 10], size: size, metrics: flatMetrics)
        #expect(layout.ribbons[0].sourceThickness > 18)
        #expect(layout.ribbons[0].targetThickness == 18)
    }

    @Test("height(count: 0, metrics:) is stable and matches the max(count, 1) guard")
    func sr_124275e2_ak_bqyw_heightZeroCountIsStable() {
        let zero = MuscleSankeyLayout.height(count: 0, metrics: metrics)
        let one = MuscleSankeyLayout.height(count: 1, metrics: metrics)
        #expect(zero == one)
        #expect(zero == max(metrics.sourceHeight, metrics.slotHeight))
    }

    @Test("all-zero percents produce finite rects via the max(1, total) guard, not NaN")
    func sr_124275e2_ak_bqyw_allZeroPercentsProduceFiniteRects() {
        let layout = MuscleSankeyLayout(percents: [0, 0, 0], size: size, metrics: metrics)

        #expect(layout.sourceFrame.minX.isFinite && layout.sourceFrame.minY.isFinite)
        #expect(layout.sourceFrame.width.isFinite && layout.sourceFrame.height.isFinite)

        for target in layout.targets {
            #expect(target.frame.minX.isFinite && target.frame.minY.isFinite)
            #expect(target.frame.width.isFinite && target.frame.height.isFinite)
        }

        for ribbon in layout.ribbons {
            #expect(ribbon.sourceTop.isFinite)
            #expect(ribbon.sourceThickness.isFinite)
            #expect(ribbon.targetTop.isFinite)
            #expect(ribbon.targetThickness.isFinite)
            #expect(ribbon.startX.isFinite)
            #expect(ribbon.endX.isFinite)
            #expect(ribbon.midX.isFinite)
        }
    }
}
