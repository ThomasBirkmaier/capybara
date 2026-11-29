import Testing
import Foundation
@testable import CapybaraTraining

/// `CrashedSessionNormalizer`: restores the "a peeked state is always paused" invariant after a
/// force-quit/crash left `ActiveWorkoutState` running forever (issue #319). Pins the anchor
/// design — pause at the latest `LoggedSet.completedAt`, clamped, never at the crash-blind
/// `Date()` — and its deliberate undercount trade-off.
@Suite("CrashedSessionNormalizer")
struct CrashedSessionNormalizerTests {

    @Test("A running state with a later completedAt anchor normalizes with accumulated measured to the anchor, not now")
    func sr_eb2f30f4_ak_qgbh_normalizesToAnchorNotNow() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let anchor = Date(timeIntervalSince1970: 1_300) // 300s after runningSince
        let now = Date(timeIntervalSince1970: 5_000) // the crash-to-relaunch dead span
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: anchor, now: now)

        #expect(normalized?.accumulated == 300)
        #expect(normalized?.isRunning == false)
        // The dead span (anchor → now) must NOT be folded in.
        #expect(normalized?.accumulated != now.timeIntervalSince(runningSince))
    }

    @Test("Without an anchor the first set's marker still counts: the pause is where that set was logged")
    func sr_eb2f30f4_ak_rfj8_firstSetMarkerIsEvidence() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let now = Date(timeIntervalSince1970: 5_000)
        // First set logged 20 minutes in, then reopened: no completedAt is left to anchor at.
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)
            .markingFirstSet(at: runningSince.addingTimeInterval(1_200))

        let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: nil, now: now)

        #expect(normalized?.accumulated == 1_200)
        #expect(normalized?.firstSetElapsed == 1_200)
        #expect(normalized?.isRunning == false)
    }

    @Test("A first set from an earlier run adds nothing, and a later anchor still wins")
    func sr_eb2f30f4_ak_rfj8_firstSetMarkerNeverShortensOrInvents() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let now = Date(timeIntervalSince1970: 5_000)
        // The marker lies in time already accumulated: the orphaned run still contributes zero.
        let earlier = ActiveWorkoutState(
            dayId: UUID(), accumulated: 900, runningSince: runningSince, firstSetElapsed: 300
        )
        #expect(CrashedSessionNormalizer.normalize(state: earlier, anchor: nil, now: now)?.accumulated == 900)

        // A set logged after the first one anchors later than the marker.
        let marked = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)
            .markingFirstSet(at: runningSince.addingTimeInterval(120))
        let anchor = runningSince.addingTimeInterval(600)
        #expect(CrashedSessionNormalizer.normalize(state: marked, anchor: anchor, now: now)?.accumulated == 600)

        // A marker beyond `now` (never trusted blindly) is clamped to `now`.
        let wild = ActiveWorkoutState(
            dayId: UUID(), accumulated: 0, runningSince: runningSince, firstSetElapsed: 99_999
        )
        #expect(CrashedSessionNormalizer.normalize(state: wild, anchor: nil, now: now)?.accumulated == 4_000)
    }

    @Test("A running state with no anchor normalizes with the orphaned segment contributing zero")
    func sr_eb2f30f4_ak_rfj8_noAnchorContributesZero() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let now = Date(timeIntervalSince1970: 5_000)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 42, runningSince: runningSince)

        let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: nil, now: now)

        #expect(normalized?.accumulated == 42) // untouched pre-existing total, zero added
        #expect(normalized?.isRunning == false)
    }

    @Test("An anchor before runningSince is clamped up to runningSince — contributes zero, never negative")
    func sr_eb2f30f4_ak_qgbh_anchorBeforeRunningSinceClamped() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let anchor = Date(timeIntervalSince1970: 500) // before runningSince — never trust decoded data
        let now = Date(timeIntervalSince1970: 5_000)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: anchor, now: now)

        #expect(normalized?.accumulated == 0)
    }

    @Test("An anchor after now is clamped down to now")
    func sr_eb2f30f4_ak_qgbh_anchorAfterNowClamped() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let anchor = Date(timeIntervalSince1970: 9_999) // in the future relative to `now`
        let now = Date(timeIntervalSince1970: 5_000)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: anchor, now: now)

        #expect(normalized?.accumulated == now.timeIntervalSince(runningSince))
    }

    @Test("An already-paused state is returned unchanged")
    func sr_eb2f30f4_ak_j9th_alreadyPausedUnchanged() {
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 123, runningSince: nil)
        let normalized = CrashedSessionNormalizer.normalize(
            state: state, anchor: Date(), now: Date()
        )
        #expect(normalized == state)
    }

    @Test("A nil state stays nil")
    func sr_eb2f30f4_ak_j9th_nilStateStaysNil() {
        let normalized = CrashedSessionNormalizer.normalize(state: nil, anchor: Date(), now: Date())
        #expect(normalized == nil)
    }

    @Test("Recorded pause spans and firstSetElapsed survive normalization")
    func sr_eb2f30f4_ak_j9th_pausesAndFirstSetElapsedSurvive() {
        let runningSince = Date(timeIntervalSince1970: 2_000)
        let now = Date(timeIntervalSince1970: 9_000)
        let priorPause = ActiveWorkoutState.PauseSpan(
            start: Date(timeIntervalSince1970: 500), end: Date(timeIntervalSince1970: 900)
        )
        let state = ActiveWorkoutState(
            dayId: UUID(), accumulated: 400, runningSince: runningSince,
            firstSetElapsed: 55, pauses: [priorPause]
        )

        let normalized = CrashedSessionNormalizer.normalize(state: state, anchor: nil, now: now)

        #expect(normalized?.firstSetElapsed == 55)
        #expect(normalized?.pauses.count == 2) // the prior span, plus the new one opened by normalizing
        #expect(normalized?.pauses.first == priorPause)
    }

    @Test("Normalizing twice is idempotent")
    func sr_eb2f30f4_ak_j9th_normalizingTwiceIsIdempotent() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let anchor = Date(timeIntervalSince1970: 1_300)
        let now = Date(timeIntervalSince1970: 5_000)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let once = CrashedSessionNormalizer.normalize(state: state, anchor: anchor, now: now)
        let twice = CrashedSessionNormalizer.normalize(state: once, anchor: anchor, now: now)

        #expect(once == twice)
    }
}
