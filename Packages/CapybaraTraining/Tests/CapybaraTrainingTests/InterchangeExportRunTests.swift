import Testing
import Foundation
@testable import CapybaraTraining

/// The Claude exchange's export state (issue #497): visible progress and outcome, and a hung
/// write that neither blocks the next attempt nor overwrites a newer result when it ends late.
@Suite("InterchangeExportRun")
struct InterchangeExportRunTests {

    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func summary(_ bytes: Int) -> InterchangeExportRun.Summary {
        InterchangeExportRun.Summary(contextBytes: bytes, historyBytes: nil, historyCurrent: true)
    }

    @Test func sr_1fb0da5c_ak_tcsp_startsIdleAndNotWriting() {
        let run = InterchangeExportRun()
        #expect(run.status == .idle)
        #expect(!run.isWriting)
    }

    @Test func sr_1fb0da5c_ak_tcsp_successRecordsTimeAndSize() {
        var run = InterchangeExportRun()
        let token = run.begin()
        #expect(run.status == .exporting)
        #expect(run.isWriting)
        let recorded = run.finish(token, succeededAt: date, summary: summary(1_234))
        #expect(recorded)
        #expect(run.status == .succeeded(date: date, summary: summary(1_234)))
        #expect(!run.isWriting)
    }

    @Test func sr_1fb0da5c_ak_tcsp_failureRecordsMessage() {
        var run = InterchangeExportRun()
        let token = run.begin()
        let recorded = run.fail(token, message: "denied")
        #expect(recorded)
        #expect(run.status == .failed(message: "denied"))
        #expect(!run.isWriting)
    }

    @Test func sr_1fb0da5c_ak_x4gn_timeoutFreesTheSlotForANewWrite() {
        var run = InterchangeExportRun()
        let hung = run.begin()
        let timedOut = run.timeOut(hung)
        #expect(timedOut)
        #expect(run.status == .timedOut)
        #expect(!run.isWriting)
        _ = run.begin()
        #expect(run.status == .exporting)
    }

    @Test func sr_1fb0da5c_ak_x4gn_lateSuccessOfATimedOutWriteCountsWhileItIsTheLatest() {
        var run = InterchangeExportRun()
        let slow = run.begin()
        run.timeOut(slow)
        let recorded = run.finish(slow, succeededAt: date, summary: summary(5))
        #expect(recorded)
        #expect(run.status == .succeeded(date: date, summary: summary(5)))
    }

    @Test func sr_1fb0da5c_ak_x4gn_lateOutcomeOfATimedOutWriteIsIgnoredOnceANewerOneStarted() {
        var run = InterchangeExportRun()
        let hung = run.begin()
        run.timeOut(hung)
        let next = run.begin()
        let lateSuccess = run.finish(hung, succeededAt: date, summary: summary(1))
        #expect(!lateSuccess)
        let lateFailure = run.fail(hung, message: "late")
        #expect(!lateFailure)
        #expect(run.status == .exporting)
        let recorded = run.finish(next, succeededAt: date, summary: summary(2))
        #expect(recorded)
        #expect(run.status == .succeeded(date: date, summary: summary(2)))
    }

    @Test func sr_1fb0da5c_ak_x4gn_timeoutAfterTheWriteEndedChangesNothing() {
        var run = InterchangeExportRun()
        let token = run.begin()
        run.finish(token, succeededAt: date, summary: summary(3))
        let timedOut = run.timeOut(token)
        #expect(!timedOut)
        #expect(run.status == .succeeded(date: date, summary: summary(3)))
    }

    @Test func sr_1fb0da5c_ak_tcsp_failureBeforeAWriteShowsUnlessOneIsRunning() {
        var run = InterchangeExportRun()
        run.failWithoutWrite(message: "no folder")
        #expect(run.status == .failed(message: "no folder"))
        let token = run.begin()
        run.failWithoutWrite(message: "ignored")
        #expect(run.status == .exporting)
        run.finish(token, succeededAt: date, summary: summary(4))
        #expect(run.status == .succeeded(date: date, summary: summary(4)))
    }
}
