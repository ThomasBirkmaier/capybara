import Testing
@testable import CapybaraTraining

/// `CopyFeedback`: the generation-token expiry rule behind the "Copied" indicator (issue #323).
@Suite("CopyFeedback")
struct CopyFeedbackTests {

    @Test("A stale generation's expiry must not clear a newer tap's indicator")
    func sr_62b1ffcd_ak_gyyh_staleGenerationDoesNotClear() {
        #expect(CopyFeedback.shouldClear(expiring: 1, current: 2) == false)
    }

    @Test("The current generation's expiry clears the indicator")
    func sr_62b1ffcd_ak_gyyh_currentGenerationClears() {
        #expect(CopyFeedback.shouldClear(expiring: 2, current: 2) == true)
    }
}
