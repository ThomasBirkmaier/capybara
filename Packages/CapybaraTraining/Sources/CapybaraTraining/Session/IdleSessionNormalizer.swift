import Foundation

/// Caps a session's wall-clock elapsed time once it has gone quiet (issue #352): a stopwatch left
/// RUNNING with no logged set for longer than `defaultIdleThreshold` is treated as paused, anchored
/// at the last `LoggedSet.completedAt` rather than `now`. This covers the training screen staying
/// open with no set logged — screen on OR off, short of a deliberate minimize — where the cap is
/// the only automatic pause left (issue #388 removed the other one, keyed on `scenePhase`): without
/// it nothing else in the app would pause the stopwatch, and it would accrue wall-clock time
/// forever (the issue's own reproduction: 16 h stamped as a day's `durationSeconds`).
///
/// Sibling to `CrashedSessionNormalizer` (issue #319), same anchor/clamp discipline, different
/// trigger: that one fires ONCE, at launch, for a crash discovered after the fact and always
/// normalizes an orphaned running state unconditionally; this one is re-evaluated continuously
/// while the session screen is visible and only normalizes once the gap since the last activity
/// exceeds `threshold` — a routine long rest between sets must not be mistaken for idle.
///
/// Anchoring at the last logged set — never at `now` — deliberately UNDERCOUNTS the idle tail,
/// exactly as `CrashedSessionNormalizer` does: an under-reported duration is a small inaccuracy, an
/// over-reported one would silently poison `SessionStatsStrip` and the
/// exported report.
///
/// The cap must also be reversible — see `resumeIfActivityResumed` — since nothing else ever
/// un-pauses a stopwatch this type paused: an athlete who comes back and keeps training in the
/// same open sheet needs their pause span closed and the stopwatch running again, or the idle
/// gap alone would grow to swallow every set gap logged afterward too.
nonisolated public enum IdleSessionNormalizer {
    /// The shipped idle threshold — 30 minutes. Exposed as a parameter (not a Settings toggle,
    /// decided) purely so tests can drive it directly.
    public static let defaultIdleThreshold: TimeInterval = 30 * 60

    /// `state` unchanged if `nil` or already paused (delegates to `ActiveWorkoutState.paused(at:)`,
    /// itself a no-op on an already-paused state, so this is idempotent too). A running state is
    /// left untouched — no write, no churn — while `now` is within `threshold` of the last
    /// activity: the ordinary case, a long rest between sets. Past the threshold, paused at
    /// `lastActivity` (falling back to `runningSince` when nothing has been logged this run, and
    /// never pulled earlier than `runningSince` — a set logged before this run started must not
    /// backdate the anchor), clamped into `[runningSince, now]` — copied verbatim from
    /// `CrashedSessionNormalizer` so the two clamps cannot drift apart.
    ///
    /// Live review K-2: in the session's very first run before any logged set (`lastActivity ==
    /// nil`, nothing accumulated, never paused) the stopwatch was started on purpose ("Start
    /// training", issue #601), so the time behind it is warm-up and mobility, not a forgotten
    /// screen. There the cap keeps `threshold` of it and pauses at `runningSince + threshold`:
    /// the header freezes at the cap instead of falling back to 0:00. Once, per session: a later
    /// run (after a minimize, or a reopened only set) anchors at its own start as before, and
    /// after a logged set the anchor stays the set (the undercount above). The span is marked
    /// `isIdleCap`, which `shouldResumeOnReturn` reads.
    public static func normalize(
        state: ActiveWorkoutState?,
        lastActivity: Date?,
        now: Date,
        threshold: TimeInterval = defaultIdleThreshold
    ) -> ActiveWorkoutState? {
        guard let state, let runningSince = state.runningSince else { return state }
        let anchor = max(lastActivity ?? runningSince, runningSince)
        guard now.timeIntervalSince(anchor) > threshold else { return state }
        let isFirstRun = lastActivity == nil && state.accumulated == 0 && state.pauses.isEmpty
        var creditedAnchor = isFirstRun ? anchor.addingTimeInterval(max(0, threshold)) : anchor
        // The first set's marker is evidence like a logged set (see `CrashedSessionNormalizer`):
        // the stopwatch showed `firstSetElapsed` when that set was logged, so the cap never
        // pauses earlier, even when the set was reopened or deleted since.
        if let firstSet = state.firstSetElapsed, firstSet > state.accumulated {
            creditedAnchor = max(creditedAnchor, runningSince.addingTimeInterval(firstSet - state.accumulated))
        }
        let lowerBound = min(runningSince, now)
        let upperBound = max(runningSince, now)
        let clampedAnchor = min(max(creditedAnchor, lowerBound), upperBound)
        return state.paused(at: clampedAnchor, isIdleCap: true)
    }

    /// The inverse of `normalize` — resumes a stopwatch the idle cap itself paused, once a set is
    /// demonstrably logged after the cap fired. Nothing else can un-pause this particular pause:
    /// `normalize` only ever fires in the one scenario (session screen open, no deliberate
    /// minimize, screen on or off) where `RootTabView`'s `workoutRoute`-driven resume never runs,
    /// so left one-directional the cap would stay stuck forever — freezing the header display,
    /// AND (worse) leaving the pause span `normalize` opened permanently open, which would make
    /// `closedPauseIntervals(at:)` close it at finish time and silently exclude every set gap
    /// logged after the idle from `RestTimeAnalytics`, not just the idle gap itself.
    ///
    /// Applies only to an already-paused state carrying a still-OPEN pause span
    /// (`pauses.last?.end == nil`) — i.e. one this very function's sibling opened, never a pause
    /// from any other source (minimize), which are always closed by their own resume before a
    /// later tick could observe them still open. Fires only when `lastActivity` is
    /// strictly AFTER that span's start, anchoring the resume at `lastActivity` itself — not
    /// `now` — since that is the moment a set was genuinely logged and therefore training,
    /// mirroring `normalize`'s own anchor-at-real-evidence discipline. Returns `state` unchanged
    /// (idempotent, since a resumed state's `runningSince` is non-nil) when there's no open span,
    /// `lastActivity` doesn't postdate it, or the state isn't paused to begin with.
    public static func resumeIfActivityResumed(
        state: ActiveWorkoutState?, lastActivity: Date?
    ) -> ActiveWorkoutState? {
        guard let state, state.runningSince == nil,
              let openSpan = state.pauses.last, openSpan.end == nil,
              let lastActivity, lastActivity > openSpan.start
        else { return state }
        return state.resumed(at: lastActivity)
    }

    /// Guards `RootTabView`'s `workoutRoute` reopen resume (issue #361, wave-1 review): without
    /// this, returning to the app re-arms a stopwatch this very normalizer just capped, because
    /// that resume path only checks `!state.isRunning` — true for ANY pause, idle-capped or not —
    /// and unconditionally writes `state.resumed(at: now)`. The fix the issue itself proposed
    /// (recognise the cap by "starts at or before the day's `latestCompletedAt`") does not fully
    /// close the bug: `normalize`'s anchor is `max(lastActivity ?? runningSince, runningSince)`,
    /// so a set logged, then a brief minimize-and-reopen (`screenOpened` writes
    /// `state.resumed(at: now)`, re-anchoring `runningSince` to the reopen time) BEFORE going idle
    /// anchors the cap at that later `runningSince`, strictly AFTER `latestCompletedAt` — the
    /// proposed predicate reads false and the bug persists. It also can't fire before a session's
    /// first set, where `latestCompletedAt` is nil.
    ///
    /// Taken instead — recognise the cap by the age of its own pause, not by comparing it to a
    /// logged set at all: an idle-cap pause is by construction only ever opened once the gap
    /// already exceeds `threshold`, so its span is always at least `threshold` old the instant it's
    /// created and only grows older; a minimize pause is only as old as the athlete was away from
    /// the training screen, which is normally far younger. Returns `false` (block the resume)
    /// **iff** the last pause span is still open (`end == nil`) AND `now.timeIntervalSince(span.start)
    /// > threshold` — mirroring `normalize`'s own boundary discipline, where exactly-at-threshold
    /// reads as "still training", not idle. Returns `true` (resume as usual) for every other shape:
    /// an open span younger than the threshold — this IS the ordinary minimize pause, since this
    /// guard runs before `screenOpened` ever calls `state.resumed(at:)` to close it, so
    /// it is still open (and young) at the moment this predicate sees it — or a last span that's
    /// already closed, or no pause spans at all, both reachable only for a legacy payload predating
    /// pause-span recording (#269): `ActiveWorkoutState.paused(at:)` itself always appends an open
    /// span, so a currently-paused state can carry a closed-or-absent last span only if it was
    /// never routed through that mutator in the first place.
    ///
    /// Accepted behavioural consequence: reopening a session idle-capped for longer than the
    /// threshold also no longer re-arms the stopwatch by itself — the stopwatch waits for actual
    /// evidence of training, and `resumeIfActivityResumed` above picks it back up on the next tick
    /// once a set is logged, anchored at that set. This resume is not passive: the single call
    /// site, `SessionCoordinator.screenOpened`, fires on the `workoutRoute` nil → non-nil
    /// transition alone, i.e. the athlete deliberately tapping the Start tab's peek bar to come
    /// back to a minimized session. A reopen after a longer-than-threshold minimize therefore also
    /// leaves the header frozen until the next set is logged. That is chosen, not overlooked — an
    /// explicit tap says the athlete is back at the phone, not that they were training for the half
    /// hour behind them, and #352's whole direction is to undercount rather than enshrine
    /// wall-clock time nobody trained through.
    ///
    /// Since live review K-2 the cap before the first set opens its span at `runningSince +
    /// threshold`, so the span's age no longer tells it apart from a minimize. The cap therefore
    /// marks its span (`PauseSpan.isIdleCap`), and a marked open span always refuses the resume;
    /// the age test stays for spans from before the marker.
    public static func shouldResumeOnReturn(
        state: ActiveWorkoutState, now: Date, threshold: TimeInterval = defaultIdleThreshold
    ) -> Bool {
        guard let span = state.pauses.last, span.end == nil else { return true }
        if span.isIdleCap == true { return false }
        return now.timeIntervalSince(span.start) <= threshold
    }
}
