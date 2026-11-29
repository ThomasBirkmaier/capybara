import Testing
import Foundation
@testable import CapybaraTraining

/// `IdleSessionNormalizer`: caps a stopwatch left running with no logged set for longer than the
/// idle threshold (issue #352) — since issue #388 removed the `scenePhase` observer, this is the
/// sole automatic pause trigger left, covering the case nothing else in the app watches for: the
/// screen stays on, the session screen stays open, and nothing gets logged. Pins the anchor
/// design — pause at the latest `LoggedSet.completedAt`, never at the idle-blind `Date()` — its
/// threshold gate, and its deliberate undercount trade-off.
@Suite("IdleSessionNormalizer")
struct IdleSessionNormalizerTests {

    @Test("A running state idle past the threshold pauses at the last set's completedAt, not at now — the 16-hour reproduction")
    func sr_4e5138c5_ak_fc0g_idlePastThresholdPausesAtLastActivityNotNow() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let lastActivity = runningSince.addingTimeInterval(2 * 3_600) // last set 2h into the run
        let now = runningSince.addingTimeInterval(16 * 3_600) // the reproduction: 16h later
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)

        #expect(normalized?.isRunning == false)
        #expect(normalized?.accumulated == lastActivity.timeIntervalSince(runningSince))
        // The dead span (lastActivity → now) must NOT be folded in.
        #expect(normalized?.accumulated != now.timeIntervalSince(runningSince))
    }

    @Test("A running state within the threshold is returned unchanged — a normal long rest")
    func sr_4e5138c5_ak_fc0g_withinThresholdUnchanged() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let lastActivity = runningSince.addingTimeInterval(5 * 60)
        let now = lastActivity.addingTimeInterval(20 * 60) // 20 minutes idle, threshold is 30
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)

        #expect(normalized == state)
    }

    @Test("Exactly at the threshold is unchanged — the boundary is inclusive of \"still training\"")
    func sr_4e5138c5_ak_fc0g_exactlyAtThresholdUnchanged() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let lastActivity = runningSince.addingTimeInterval(60)
        let now = lastActivity.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)

        #expect(normalized == state)
    }

    @Test("lastActivity == nil: a session with nothing logged is still capped, but keeps the threshold (live review K-2)")
    func sr_4e5138c5_ak_cvfx_nilLastActivityKeepsThreshold() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let now = runningSince.addingTimeInterval(3 * 3_600)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: nil, now: now)

        #expect(normalized?.isRunning == false)
        // The warm-up after "Start training" counts up to the cap, it isn't wiped to zero.
        #expect(normalized?.accumulated == IdleSessionNormalizer.defaultIdleThreshold)
        #expect(normalized?.pauses.last?.start == runningSince.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold))
        #expect(normalized?.pauses.last?.isIdleCap == true)
    }

    @Test("A later run before any set (after a minimize) anchors at its own start, crediting nothing again")
    func sr_4e5138c5_ak_cvfx_laterRunBeforeFirstSetCreditsNothing() {
        let start = Date(timeIntervalSince1970: 0)
        // 20 min warm-up, minimized, resumed at 60 min: one pause span, 20 min accumulated.
        let resumedAt = start.addingTimeInterval(60 * 60)
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: start)
            .paused(at: start.addingTimeInterval(20 * 60))
            .resumed(at: resumedAt)
        let now = resumedAt.addingTimeInterval(2 * 3_600)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: nil, now: now)

        #expect(normalized?.isRunning == false)
        // Date arithmetic is not exact in binary floating point; compare within a millisecond.
        #expect(abs((normalized?.accumulated ?? 0) - 20 * 60) < 0.001)
        #expect(normalized?.pauses.last?.start == resumedAt)
    }

    @Test("Before the first set the elapsed time never drops when the cap fires (live review K-2)")
    func sr_4e5138c5_ak_cvfx_capBeforeFirstSetNeverDrops() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)
        let threshold = IdleSessionNormalizer.defaultIdleThreshold
        let justBefore = runningSince.addingTimeInterval(threshold)
        let justAfter = runningSince.addingTimeInterval(threshold + 5)

        let before = IdleSessionNormalizer.normalize(state: state, lastActivity: nil, now: justBefore) ?? state
        let after = IdleSessionNormalizer.normalize(state: state, lastActivity: nil, now: justAfter) ?? state

        #expect(before.elapsed(at: justBefore) == threshold)
        #expect(after.elapsed(at: justAfter) == threshold)
    }

    @Test("After a logged set the cap still anchors at the set, and marks its span")
    func sr_4e5138c5_ak_cvfx_capAfterSetAnchorsAtSetAndMarksSpan() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let lastActivity = runningSince.addingTimeInterval(600)
        let now = lastActivity.addingTimeInterval(2 * 3_600)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)

        #expect(normalized?.accumulated == 600)
        #expect(normalized?.pauses.last?.isIdleCap == true)
    }

    @Test("lastActivity before runningSince does not pull the anchor backwards")
    func sr_4e5138c5_ak_fc0g_lastActivityBeforeRunningSinceNotBackdated() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let lastActivity = Date(timeIntervalSince1970: 500) // before runningSince — stale data
        let now = runningSince.addingTimeInterval(3 * 3_600)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)

        #expect(normalized?.accumulated == 0) // anchored at runningSince, not the stale lastActivity
    }

    @Test("lastActivity after now is clamped — mirrors CrashedSessionNormalizerTests.anchorAfterNowClamped")
    func sr_4e5138c5_ak_fc0g_lastActivityAfterNowClamped() {
        let runningSince = Date(timeIntervalSince1970: 1_000)
        let now = Date(timeIntervalSince1970: 5_000)
        let lastActivity = Date(timeIntervalSince1970: 9_999) // in the future relative to `now`
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        // A future `lastActivity` always reads as "just happened" (`now - anchor` is negative),
        // so it never crosses a realistic, non-negative threshold on its own — the gate is
        // deliberately bypassed here with a negative threshold purely to isolate the clamp-safety
        // net below (never trust a caller-supplied/decoded anchor blindly), the same thing
        // `CrashedSessionNormalizer` — which has no gate at all — verifies unconditionally.
        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: lastActivity, now: now, threshold: -10_000
        )

        #expect(normalized?.accumulated == now.timeIntervalSince(runningSince))
    }

    @Test("An already-paused state is unchanged; a nil state stays nil")
    func sr_4e5138c5_ak_n660_alreadyPausedAndNilUnchanged() {
        let paused = ActiveWorkoutState(dayId: UUID(), accumulated: 123, runningSince: nil)
        let normalizedPaused = IdleSessionNormalizer.normalize(state: paused, lastActivity: Date(), now: Date())
        #expect(normalizedPaused == paused)

        let normalizedNil = IdleSessionNormalizer.normalize(state: nil, lastActivity: Date(), now: Date())
        #expect(normalizedNil == nil)
    }

    @Test("Normalizing twice is idempotent")
    func sr_4e5138c5_ak_n660_normalizingTwiceIsIdempotent() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let lastActivity = runningSince.addingTimeInterval(60)
        let now = runningSince.addingTimeInterval(3 * 3_600)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let once = IdleSessionNormalizer.normalize(state: state, lastActivity: lastActivity, now: now)
        let twice = IdleSessionNormalizer.normalize(state: once, lastActivity: lastActivity, now: now)

        #expect(once == twice)
    }

    @Test("firstSetElapsed and existing pauses survive normalization")
    func sr_4e5138c5_ak_n660_firstSetElapsedAndPausesSurvive() {
        let runningSince = Date(timeIntervalSince1970: 2_000)
        let now = runningSince.addingTimeInterval(3 * 3_600)
        let priorPause = ActiveWorkoutState.PauseSpan(
            start: Date(timeIntervalSince1970: 500), end: Date(timeIntervalSince1970: 900)
        )
        let state = ActiveWorkoutState(
            dayId: UUID(), accumulated: 400, runningSince: runningSince,
            firstSetElapsed: 55, pauses: [priorPause]
        )

        let normalized = IdleSessionNormalizer.normalize(state: state, lastActivity: nil, now: now)

        #expect(normalized?.firstSetElapsed == 55)
        #expect(normalized?.pauses.count == 2) // the prior span, plus the new one opened by normalizing
        #expect(normalized?.pauses.first == priorPause)
    }

    // MARK: - resumeIfActivityResumed (the reverse direction)

    private func pausedByIdleCap(runningSince: Date, openSpanStart: Date) -> ActiveWorkoutState {
        ActiveWorkoutState(
            dayId: UUID(), accumulated: openSpanStart.timeIntervalSince(runningSince),
            runningSince: nil,
            pauses: [ActiveWorkoutState.PauseSpan(start: openSpanStart, end: nil)]
        )
    }

    @Test("Resumes when lastActivity postdates the open span's start")
    func sr_4e5138c5_ak_x9hg_resumesWhenActivityAfterOpenSpanStart() {
        let openSpanStart = Date(timeIntervalSince1970: 1_000)
        let state = pausedByIdleCap(runningSince: Date(timeIntervalSince1970: 0), openSpanStart: openSpanStart)
        let lastActivity = openSpanStart.addingTimeInterval(60)

        let resumed = IdleSessionNormalizer.resumeIfActivityResumed(state: state, lastActivity: lastActivity)

        #expect(resumed?.isRunning == true)
        #expect(resumed?.runningSince == lastActivity)
        #expect(resumed?.pauses.last?.end == lastActivity)
    }

    @Test("Does not resume when lastActivity is before the open span's start")
    func sr_4e5138c5_ak_x9hg_doesNotResumeWhenActivityBeforeOpenSpanStart() {
        let openSpanStart = Date(timeIntervalSince1970: 1_000)
        let state = pausedByIdleCap(runningSince: Date(timeIntervalSince1970: 0), openSpanStart: openSpanStart)
        let lastActivity = openSpanStart.addingTimeInterval(-60)

        let resumed = IdleSessionNormalizer.resumeIfActivityResumed(state: state, lastActivity: lastActivity)

        #expect(resumed == state)
    }

    @Test("Does not resume when lastActivity exactly equals the open span's start")
    func sr_4e5138c5_ak_x9hg_doesNotResumeWhenActivityEqualsOpenSpanStart() {
        let openSpanStart = Date(timeIntervalSince1970: 1_000)
        let state = pausedByIdleCap(runningSince: Date(timeIntervalSince1970: 0), openSpanStart: openSpanStart)

        let resumed = IdleSessionNormalizer.resumeIfActivityResumed(state: state, lastActivity: openSpanStart)

        #expect(resumed == state)
    }

    @Test("Does not resume a state with no open span (already closed, or never paused by the cap)")
    func sr_4e5138c5_ak_x9hg_doesNotResumeWithNoOpenSpan() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let closedSpan = ActiveWorkoutState.PauseSpan(
            start: Date(timeIntervalSince1970: 1_000), end: Date(timeIntervalSince1970: 1_100)
        )
        let state = ActiveWorkoutState(
            dayId: UUID(), accumulated: 1_000, runningSince: nil, pauses: [closedSpan]
        )

        let resumed = IdleSessionNormalizer.resumeIfActivityResumed(
            state: state, lastActivity: Date(timeIntervalSince1970: 5_000)
        )

        #expect(resumed == state)

        // A state with NO pauses at all (never idle-capped) is equally untouched.
        let neverPaused = ActiveWorkoutState(dayId: UUID(), accumulated: 500, runningSince: nil)
        let stillUnchanged = IdleSessionNormalizer.resumeIfActivityResumed(
            state: neverPaused, lastActivity: Date(timeIntervalSince1970: 5_000)
        )
        #expect(stillUnchanged == neverPaused)
    }

    @Test("Does not resume a running state")
    func sr_4e5138c5_ak_x9hg_doesNotResumeRunningState() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let resumed = IdleSessionNormalizer.resumeIfActivityResumed(
            state: state, lastActivity: runningSince.addingTimeInterval(3_600)
        )

        #expect(resumed == state)
    }

    @Test("resumeIfActivityResumed is idempotent")
    func sr_4e5138c5_ak_x9hg_resumeIsIdempotent() {
        let openSpanStart = Date(timeIntervalSince1970: 1_000)
        let state = pausedByIdleCap(runningSince: Date(timeIntervalSince1970: 0), openSpanStart: openSpanStart)
        let lastActivity = openSpanStart.addingTimeInterval(60)

        let once = IdleSessionNormalizer.resumeIfActivityResumed(state: state, lastActivity: lastActivity)
        let twice = IdleSessionNormalizer.resumeIfActivityResumed(state: once, lastActivity: lastActivity)

        #expect(once == twice)
    }

    // MARK: - shouldResumeOnReturn (issue #361 — guards the foreground-return resume)

    @Test("An open pause older than the threshold refuses the return-resume")
    func sr_4e5138c5_ak_x9hg_openPauseOlderThanThresholdRefusesResume() {
        let openSpanStart = Date(timeIntervalSince1970: 0)
        let state = pausedByIdleCap(runningSince: openSpanStart, openSpanStart: openSpanStart)
        let now = openSpanStart.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold + 1)

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: now) == false)
    }

    @Test("An open pause younger than the threshold allows the ordinary background-and-return")
    func sr_4e5138c5_ak_x9hg_openPauseYoungerThanThresholdAllowsResume() {
        let openSpanStart = Date(timeIntervalSince1970: 0)
        let state = pausedByIdleCap(runningSince: openSpanStart, openSpanStart: openSpanStart)
        let now = openSpanStart.addingTimeInterval(60)

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: now) == true)
    }

    @Test("An open pause of exactly the threshold allows resume — mirrors normalize's inclusive boundary")
    func sr_4e5138c5_ak_x9hg_openPauseExactlyAtThresholdAllowsResume() {
        let openSpanStart = Date(timeIntervalSince1970: 0)
        let state = pausedByIdleCap(runningSince: openSpanStart, openSpanStart: openSpanStart)
        let now = openSpanStart.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold)

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: now) == true)
    }

    @Test("An open span the cap marked refuses the return-resume however young it is (live review K-2)")
    func sr_4e5138c5_ak_x9hg_markedIdleCapSpanRefusesResume() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)
        let capFires = runningSince.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold + 1)
        guard let capped = IdleSessionNormalizer.normalize(state: state, lastActivity: nil, now: capFires) else {
            Issue.record("normalize unexpectedly returned nil")
            return
        }

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: capped, now: capFires.addingTimeInterval(10)) == false)
    }

    @Test("A minimize pause (unmarked) still resumes on return")
    func sr_4e5138c5_ak_x9hg_minimizePauseStillResumes() {
        let start = Date(timeIntervalSince1970: 0)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: start)
            .paused(at: start.addingTimeInterval(60))

        #expect(state.pauses.last?.isIdleCap == nil)
        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: start.addingTimeInterval(120)) == true)
    }

    @Test("A state with no pause spans at all allows resume")
    func sr_4e5138c5_ak_x9hg_noPauseSpansAllowsResume() {
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 500, runningSince: nil)

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: Date()) == true)
    }

    @Test("A state whose last span is already closed allows resume — a legacy pre-pause-recording payload")
    func sr_4e5138c5_ak_x9hg_closedLastSpanAllowsResume() {
        let closedSpan = ActiveWorkoutState.PauseSpan(
            start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 60)
        )
        let state = ActiveWorkoutState(
            dayId: UUID(), accumulated: 1_000, runningSince: nil, pauses: [closedSpan]
        )
        let now = Date(timeIntervalSince1970: 60).addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold + 1)

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: now) == true)
    }

    @Test("A running state allows resume — the caller's !isRunning guard runs first, but the predicate itself must not claim otherwise")
    func sr_4e5138c5_ak_x9hg_runningStateAllowsResume() {
        let runningSince = Date(timeIntervalSince1970: 0)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)
        let now = runningSince.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold + 1)

        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: now) == true)
    }

    @Test("The regression the issue's own predicate would miss: log → background → return → idle, capped by a REAL normalize call")
    func sr_4e5138c5_ak_x9hg_regressionLogBackgroundReturnIdleCappedByRealNormalize() {
        // T0: a set is logged.
        let t0 = Date(timeIntervalSince1970: 0)
        // T1: a brief minimize-and-reopen (back-swipe away, then tap the peek bar) —
        // RootTabView's workoutRoute-transition resume re-anchors runningSince to the reopen
        // time, strictly AFTER latestCompletedAt (T0). This is exactly the sequence the issue's
        // proposed "starts at or before latestCompletedAt" predicate cannot recognise.
        let t1 = t0.addingTimeInterval(5 * 60)
        var state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: t1)

        // T2: sits idle past the threshold with nothing further logged (lastActivity stays T0).
        let t2 = t1.addingTimeInterval(IdleSessionNormalizer.defaultIdleThreshold + 60)
        guard let capped = IdleSessionNormalizer.normalize(state: state, lastActivity: t0, now: t2) else {
            Issue.record("normalize unexpectedly returned nil")
            return
        }
        state = capped

        // The cap's anchor (t1) is indeed after latestCompletedAt (t0) — confirming the issue's own
        // predicate would read this pause as NOT idle-capped and wrongly allow the resume.
        #expect(state.pauses.last?.start == t1)
        #expect(t1 > t0)

        // Returning to the foreground now (T3) must still refuse to resume.
        let t3 = t2.addingTimeInterval(30)
        #expect(IdleSessionNormalizer.shouldResumeOnReturn(state: state, now: t3) == false)
    }

    @Test("The first set's marker is evidence: the cap never pauses before the moment it was stamped")
    func sr_4e5138c5_ak_fc0g_firstSetMarkerFloorsTheCap() {
        let start = Date(timeIntervalSince1970: 10_000)
        // The first set armed the stopwatch, the second stamped the marker five minutes in and
        // was reopened: the last activity is the first set again, at the stopwatch's start.
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: start)
            .markingFirstSet(at: start.addingTimeInterval(300))
        let now = start.addingTimeInterval(45 * 60)

        let capped = IdleSessionNormalizer.normalize(state: state, lastActivity: start, now: now)

        #expect(capped?.isRunning == false)
        #expect(capped?.accumulated == 300)
        #expect(capped?.firstSetElapsed == 300)
        #expect(capped?.pauses.last?.isIdleCap == true)
    }
}
