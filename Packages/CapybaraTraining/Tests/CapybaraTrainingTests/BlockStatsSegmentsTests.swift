import Testing
@testable import CapybaraTraining

/// `BlockStatsSegments`: which of the Statistics screen's four peer segments (issues #365, #504,
/// #505) a block can show, and which one a stale/absent selection should resolve to.
@Suite("BlockStatsSegments")
struct BlockStatsSegmentsTests {

    @Test("a resolved Active block shows all four segments, in order")
    func sr_29060e56_ak_hnm6_availableAllFourWhenResolved() {
        let segments = BlockStatsSegments.available(isInPlanning: false, hasResolvedDays: true)
        #expect(segments == [.planVsActual, .distribution, .oneRM, .exercise])
    }

    @Test("a block still in Planning hides Plan vs. actual and e1RM")
    func sr_29060e56_ak_yfcd_availableHidesLoggedSegmentsWhileInPlanning() {
        let segments = BlockStatsSegments.available(isInPlanning: true, hasResolvedDays: false)
        #expect(segments == [.distribution, .exercise])
    }

    @Test("an open block with no resolved days hides Plan vs. actual and e1RM too")
    func sr_29060e56_ak_yfcd_availableHidesLoggedSegmentsWithNoResolvedDays() {
        let segments = BlockStatsSegments.available(isInPlanning: false, hasResolvedDays: false)
        #expect(segments == [.distribution, .exercise])
    }

    @Test("resolve(selected: nil, …) opens on Plan vs. actual when available")
    func sr_29060e56_ak_hnm6_resolveNilOpensOnPlanVsActualWhenAvailable() {
        let segment = BlockStatsSegments.resolve(
            selected: nil, isInPlanning: false, hasResolvedDays: true
        )
        #expect(segment == .planVsActual)
    }

    @Test("resolve(selected: nil, …) opens on Distribution otherwise")
    func sr_29060e56_ak_yfcd_resolveNilOpensOnDistributionOtherwise() {
        let segment = BlockStatsSegments.resolve(
            selected: nil, isInPlanning: true, hasResolvedDays: false
        )
        #expect(segment == .distribution)
    }

    @Test("resolve clamps an unavailable selection to the first available segment")
    func sr_29060e56_ak_js09_resolveClampsUnavailableSelection() {
        let segment = BlockStatsSegments.resolve(
            selected: .oneRM, isInPlanning: true, hasResolvedDays: false
        )
        #expect(segment == .distribution)
    }

    @Test("resolve preserves an available selection")
    func sr_29060e56_ak_js09_resolvePreservesAvailableSelection() {
        let segment = BlockStatsSegments.resolve(
            selected: .oneRM, isInPlanning: false, hasResolvedDays: true
        )
        #expect(segment == .oneRM)
    }
}
