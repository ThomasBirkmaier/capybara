import Testing
import Foundation
@testable import CapybaraTraining

/// Issue #828: a skip of a ride segment asks first while real time is left, a tap right after the
/// app comes back is ignored, and the summary lists the rider's skips.
@Suite("RideSkipGuard")
struct RideSkipGuardTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A skip asks first however much of the segment is left")
    func sr_7990dfc5_ak_xhd9_alwaysAsks() {
        let long = Self.now.addingTimeInterval(-600)
        #expect(RideSkipGuard.response(at: Self.now, activeSince: long) == .confirm)
        #expect(RideSkipGuard.response(at: Self.now, activeSince: nil) == .confirm)
    }

    @Test("A tap within 1.5 s of coming back is ignored, a later one counts")
    func sr_7990dfc5_ak_j90n_ignoresTheWakingTap() {
        let back = Self.now
        #expect(RideSkipGuard.response(at: back, activeSince: back) == .ignore)
        #expect(RideSkipGuard.response(at: back.addingTimeInterval(1.4), activeSince: back) == .ignore)
        #expect(RideSkipGuard.response(at: back.addingTimeInterval(1.5), activeSince: back) == .confirm)
        // A clock that went back doesn't lock the button.
        #expect(RideSkipGuard.response(at: back.addingTimeInterval(-5), activeSince: back) == .confirm)
    }

    @Test("The summary lists each skipped segment with its time, not a cut or unreached one")
    func sr_7990dfc5_ak_kbrr_listsTheRidersSkips() {
        // The ride in #828: warm-up 240/240/120, interval 1200, rest 300, interval 1200, cool-down 300.
        let planned = [240, 240, 120, 1200, 300, 1200, 300]
        let skipAt: TimeInterval = 2100 + 851
        let listed = RideSkipGuard.skipped(planned: planned, skips: [skipAt], at: skipAt + 300)
        #expect(listed == [RideSkipGuard.Skipped(index: 5, skippedAt: skipAt, ridden: 851, planned: 1200)])

        // Two skips, the ride ended in the middle of the last segment: only the two are listed.
        let two = RideSkipGuard.skipped(planned: [600, 480, 300], skips: [100, 200], at: 250)
        #expect(two == [
            RideSkipGuard.Skipped(index: 0, skippedAt: 100, ridden: 100, planned: 600),
            RideSkipGuard.Skipped(index: 1, skippedAt: 200, ridden: 100, planned: 480)
        ])

        // Ended early without a skip, and a full ride: nothing.
        #expect(RideSkipGuard.skipped(planned: [600, 480], skips: [], at: 700).isEmpty)
        #expect(RideSkipGuard.skipped(planned: [600, 480], skips: [], at: 2000).isEmpty)
        // A skip taken back (no longer stored) or still ahead lists nothing.
        #expect(RideSkipGuard.skipped(planned: [600, 480], skips: [900], at: 500).isEmpty)
    }
}
