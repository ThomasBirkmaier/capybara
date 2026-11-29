import Testing
import Foundation
@testable import CapybaraTraining

/// `SessionPeekResolver`: the pure gate deciding when Start shows the minimized-session peek
/// bar (issue #178) — all 8 combinations of (state present, sheet presented, Start tab).
@Suite("SessionPeekResolver")
struct SessionPeekResolverTests {

    private let someState = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())

    @Test("Shows the peek only when a state exists, the sheet is closed, and Start is active")
    func sr_5e29a6a8_ak_tj6j_showsOnlyWhenAllThreeHold() {
        #expect(SessionPeekResolver.shouldShowPeek(
            state: someState, isSessionPresented: false, isStartTab: true
        ))
    }

    @Test(
        """
        Shows the peek for a RUNNING state too, with no isRunning gate — issue #319 makes this \
        safe by normalizing any orphaned running state to paused at launch (CrashedSessionNormalizer), \
        so a peeked state reaching here is always already paused in practice; the resolver itself \
        stays agnostic to isRunning by design, not by omission.
        """
    )
    func sr_5e29a6a8_ak_tj6j_showsPeekForRunningStateNoGateNeeded() {
        let runningState = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        #expect(runningState.isRunning)
        #expect(SessionPeekResolver.shouldShowPeek(
            state: runningState, isSessionPresented: false, isStartTab: true
        ))
    }

    @Test("No state, sheet closed, Start tab → hidden")
    func sr_5e29a6a8_ak_tj6j_noStateHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: nil, isSessionPresented: false, isStartTab: true
        ))
    }

    @Test("State present, sheet presented, Start tab → hidden (the sheet itself is showing)")
    func sr_5e29a6a8_ak_tj6j_sheetPresentedHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: someState, isSessionPresented: true, isStartTab: true
        ))
    }

    @Test("State present, sheet closed, not Start tab → hidden (peek is Start-only)")
    func sr_5e29a6a8_ak_tj6j_notStartTabHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: someState, isSessionPresented: false, isStartTab: false
        ))
    }

    @Test("No state, sheet presented, Start tab → hidden")
    func sr_5e29a6a8_ak_tj6j_noStateAndSheetPresentedHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: nil, isSessionPresented: true, isStartTab: true
        ))
    }

    @Test("No state, sheet closed, not Start tab → hidden")
    func sr_5e29a6a8_ak_tj6j_noStateAndNotStartTabHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: nil, isSessionPresented: false, isStartTab: false
        ))
    }

    @Test("State present, sheet presented, not Start tab → hidden")
    func sr_5e29a6a8_ak_tj6j_sheetPresentedAndNotStartTabHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: someState, isSessionPresented: true, isStartTab: false
        ))
    }

    @Test("No state, sheet presented, not Start tab → hidden")
    func sr_5e29a6a8_ak_tj6j_allFalseHidden() {
        #expect(!SessionPeekResolver.shouldShowPeek(
            state: nil, isSessionPresented: true, isStartTab: false
        ))
    }
}
