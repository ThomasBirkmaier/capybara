import Foundation
import Testing
@testable import CapybaraTraining

/// Review L27: the copies iOS hands the app for opened files don't pile up.
@Suite("Inbox cleanup")
struct InboxCleanupTests {

    @Test("Copies left an hour or more go; a just handed over one and one of unknown age stay")
    func sr_99a1f0b0_ak_t70w_staleInboxCopiesGo() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let files: [(name: String, added: Date?)] = [
            ("old.fit", now.addingTimeInterval(-86_400)),
            ("hour.gpx", now.addingTimeInterval(-InboxCleanup.keepFor)),
            ("fresh.tcx", now.addingTimeInterval(-60)),
            ("unknown.fit", nil)
        ]
        #expect(InboxCleanup.stale(files, now: now) == ["old.fit", "hour.gpx"])
    }
}
