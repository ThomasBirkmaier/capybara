import Foundation
import Testing
@testable import CapybaraTraining

/// Issue #1092: where a drag or a chart reading is felt, and how the resume bar gives way.
@Suite("TouchDetent")
struct TouchDetentTests {

    /// The cues of one drag through `distances`, in order, without the moves that give none.
    private static func cues(_ drag: TouchDetent.Drag, _ distances: [Double]) -> [TouchDetent.Cue] {
        var drag = drag
        return distances.compactMap { drag.moved(to: $0) }
    }

    // MARK: - Drags

    @Test("A row reaching 80 points clicks once")
    func sr_21afc1_ak_qmxx_rowReachesThreshold() {
        let row = TouchDetent.Drag.row(width: 360, towardFull: true)
        #expect(Self.cues(row, [10, 50, 79.9]).isEmpty)
        #expect(Self.cues(row, [10, 79.9, 80]) == [.threshold])
        let rightward = TouchDetent.Drag.row(width: 360, towardFull: false)
        #expect(Self.cues(rightward, [30, 95]) == [.threshold])
    }

    @Test("Moving on between 80 points and the full point clicks no more")
    func sr_21afc1_ak_rmqh_noFurtherClick() {
        // Full at 60 % of 360 = 216 points.
        let row = TouchDetent.Drag.row(width: 360, towardFull: true)
        #expect(Self.cues(row, [90, 120, 150, 215, 100, 200]) == [.threshold])
    }

    @Test("Going back below 80 points clicks once")
    func sr_21afc1_ak_d2bj_backBelowThreshold() {
        let row = TouchDetent.Drag.row(width: 360, towardFull: true)
        #expect(Self.cues(row, [90, 60, 40]) == [.threshold, .threshold])
        #expect(Self.cues(row, [90, 60, 85, 20]) == [.threshold, .threshold, .threshold, .threshold])
    }

    @Test("A left swipe past 60 % knocks once, also straight from below 80 points")
    func sr_21afc1_ak_byn5_fullSwipe() {
        let row = TouchDetent.Drag.row(width: 360, towardFull: true)
        #expect(Self.cues(row, [90, 216, 300]) == [.threshold, .full])
        #expect(Self.cues(row, [40, 250]) == [.full])
        #expect(Self.cues(row, [250, 200]) == [.full, .threshold])
        // A swipe to the right, or a row too narrow for the full point to lie past 80, has none.
        #expect(Self.cues(.row(width: 360, towardFull: false), [250, 340]) == [.threshold])
        #expect(Self.cues(.row(width: 120, towardFull: true), [90, 110]) == [.threshold])
    }

    @Test("The resume bar clicks at 40 points and again below it")
    func sr_21afc1_ak_ckf5_resumeBar() {
        let bar = TouchDetent.Drag.resumeBar()
        #expect(Self.cues(bar, [10, 39]).isEmpty)
        #expect(Self.cues(bar, [10, 40, 60]) == [.threshold])
        #expect(Self.cues(bar, [50, 30]) == [.threshold, .threshold])
    }

    @Test("A new drag starts below every point")
    func sr_21afc1_ak_ggfy_newDragStartsOver() {
        var row = TouchDetent.Drag.row(width: 360, towardFull: true)
        #expect(row.moved(to: 250) == .full)
        row.released()
        #expect(row.level == 0)
        #expect(row.moved(to: 30) == nil)
        #expect(row.moved(to: 90) == .threshold)

        var bar = TouchDetent.Drag.resumeBar()
        #expect(bar.moved(to: 45) == .threshold)
        bar.released()
        #expect(bar.moved(to: 45) == .threshold)
    }

    // MARK: - Resistance

    @Test("The bar moves less than the finger and never 80 points")
    func sr_5177eb_ak_s3rb_lessThanFinger() {
        for distance in stride(from: 1.0, through: 1000, by: 7) {
            let moved = TouchDetent.resisted(distance)
            #expect(moved < distance)
            #expect(moved < 80)
            #expect(moved > 0)
        }
        #expect(TouchDetent.resisted(1000) < 80)
    }

    @Test("A longer pull moves the bar farther")
    func sr_5177eb_ak_tx69_longerPullMovesFarther() {
        var last = 0.0
        for distance in stride(from: 1.0, through: 600, by: 3) {
            let moved = TouchDetent.resisted(distance)
            #expect(moved > last)
            last = moved
        }
    }

    @Test("A short pull follows the finger almost fully")
    func sr_5177eb_ak_yddn_shortPullFollows() {
        #expect(TouchDetent.resisted(10) >= 9)
        #expect(TouchDetent.resisted(10) < 10)
    }

    @Test("No pull or a pull downward leaves the bar in place")
    func sr_5177eb_ak_c2f1_noPullStays() {
        #expect(TouchDetent.resisted(0) == 0)
        #expect(TouchDetent.resisted(-30) == 0)
        #expect(TouchDetent.resisted(.nan) == 0)
        #expect(TouchDetent.resisted(.infinity) == 0)
    }

    // MARK: - Chart readings

    @Test("Starting to read a chart clicks once")
    func sr_26f93e_ak_cx32_firstPoint() {
        #expect(TouchDetent.readoutCue(from: nil as Int?, to: 3, isPeak: false) == .point)
    }

    @Test("Staying on the same point clicks no more")
    func sr_26f93e_ak_nq3s_samePoint() {
        #expect(TouchDetent.readoutCue(from: 3, to: 3, isPeak: false) == nil)
        #expect(TouchDetent.readoutCue(from: 3, to: 3, isPeak: true) == nil)
        let day = Date(timeIntervalSinceReferenceDate: 800_000_000)
        #expect(TouchDetent.readoutCue(from: day, to: day, isPeak: false) == nil)
    }

    @Test("Moving to another point clicks once")
    func sr_26f93e_ak_x9k4_anotherPoint() {
        let values = [96.0, 97.5, 102, 100]
        #expect(!TouchDetent.isPeak(values[1], in: values))
        #expect(TouchDetent.readoutCue(from: 0, to: 1, isPeak: TouchDetent.isPeak(values[1], in: values)) == .point)
    }

    @Test("The line's highest value knocks more firmly")
    func sr_26f93e_ak_gbdh_peakIsFirmer() {
        let values = [96.0, 97.5, 102, 100, .nan]
        #expect(TouchDetent.isPeak(102, in: values))
        #expect(TouchDetent.readoutCue(from: 1, to: 2, isPeak: TouchDetent.isPeak(values[2], in: values)) == .peak)
    }

    @Test("A flat line has no highest point")
    func sr_26f93e_ak_rz35_flatLineHasNoPeak() {
        let flat = [100.0, 100, 100]
        #expect(!TouchDetent.isPeak(100, in: flat))
        #expect(!TouchDetent.isPeak(100, in: [100]))
        #expect(!TouchDetent.isPeak(100, in: []))
        #expect(TouchDetent.readoutCue(from: 0, to: 1, isPeak: TouchDetent.isPeak(flat[1], in: flat)) == .point)
    }

    @Test("Lifting the finger clicks nothing")
    func sr_26f93e_ak_bbz3_liftIsSilent() {
        #expect(TouchDetent.readoutCue(from: 2, to: nil as Int?, isPeak: false) == nil)
        #expect(TouchDetent.readoutCue(from: 2, to: nil as Int?, isPeak: true) == nil)
    }
}
