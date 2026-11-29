import Testing
import Foundation
@testable import CapybaraTraining

/// `RestTimeAnalytics`: pure completion-to-completion "time between sets" gap math (issue #269)
/// — ordering, pause exclusion, and the average/sample-count summary.
@Suite("RestTimeAnalytics")
struct RestTimeAnalyticsTests {

    private let base = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func stamp(_ offsetSeconds: TimeInterval) -> Date {
        base.addingTimeInterval(offsetSeconds)
    }

    // MARK: - gaps(completions:pauses:)

    @Test("Three ordered completions yield two successive gaps")
    func sr_33521510_ak_pbz9_orderedGapMath() {
        let completions = [stamp(0), stamp(60), stamp(150)]
        let gaps = RestTimeAnalytics.gaps(completions: completions, pauses: [])
        #expect(gaps == [60, 90])
    }

    @Test("Unsorted input is sorted before gaps are computed")
    func sr_33521510_ak_pbz9_unsortedInputIsSorted() {
        let completions = [stamp(150), stamp(0), stamp(60)]
        let gaps = RestTimeAnalytics.gaps(completions: completions, pauses: [])
        #expect(gaps == [60, 90])
    }

    @Test("Fewer than two completions yield no gaps")
    func sr_33521510_ak_pbz9_fewerThanTwoCompletionsYieldNoGaps() {
        #expect(RestTimeAnalytics.gaps(completions: [], pauses: []) == [])
        #expect(RestTimeAnalytics.gaps(completions: [stamp(0)], pauses: []) == [])
    }

    @Test("A gap whose open interval overlaps a pause span is excluded")
    func sr_33521510_ak_z5yk_gapSpanningPauseIsExcluded() {
        let completions = [stamp(0), stamp(60), stamp(150)]
        // The pause sits strictly inside the first gap (0...60).
        let pauses = [DateInterval(start: stamp(20), end: stamp(40))]
        let gaps = RestTimeAnalytics.gaps(completions: completions, pauses: pauses)
        #expect(gaps == [90])
    }

    @Test("A pause exactly touching a gap's boundary does not exclude it")
    func sr_33521510_ak_z5yk_pauseTouchingBoundaryDoesNotExclude() {
        let completions = [stamp(0), stamp(60), stamp(150)]
        // Pause ends exactly at the first gap's start stamp (0) and another starts exactly at
        // the second gap's end stamp (150) — neither actually falls between two completions.
        let pauses = [
            DateInterval(start: stamp(-30), end: stamp(0)),
            DateInterval(start: stamp(150), end: stamp(200))
        ]
        let gaps = RestTimeAnalytics.gaps(completions: completions, pauses: pauses)
        #expect(gaps == [60, 90])
    }

    // MARK: - summary(completions:pauses:)

    @Test("summary is nil when every gap is excluded by a pause")
    func sr_33521510_ak_qvgt_summaryNilWhenAllGapsExcluded() {
        let completions = [stamp(0), stamp(60)]
        let pauses = [DateInterval(start: stamp(10), end: stamp(50))]
        #expect(RestTimeAnalytics.summary(completions: completions, pauses: pauses) == nil)
    }

    @Test("summary is nil with fewer than two completions")
    func sr_33521510_ak_qvgt_summaryNilWithFewerThanTwoCompletions() {
        #expect(RestTimeAnalytics.summary(completions: [stamp(0)], pauses: []) == nil)
    }

    @Test("summary computes the average and sample count over the included gaps")
    func sr_33521510_ak_qvgt_summaryComputesAverageAndSampleCount() {
        let completions = [stamp(0), stamp(60), stamp(150)]
        let summary = RestTimeAnalytics.summary(completions: completions, pauses: [])
        #expect(summary?.sampleCount == 2)
        #expect(summary?.averageSeconds == 75)
    }

    // MARK: - Issue #352: idle-normalized pause span excludes the idle gap

    /// The concrete link between the idle cap and the symptom it fixes (a smeared
    /// `Ø between sets 1:17:35`): a gap left open across a session that went idle long enough for
    /// `IdleSessionNormalizer` to pause it must be excluded from the average, exactly like any
    /// other pause span.
    @Test("A gap spanning the pause span created by idle normalization is excluded from the average")
    func sr_33521510_ak_z5yk_gapSpanningIdleNormalizedPauseIsExcluded() {
        let runningSince = stamp(0)
        let lastSetCompletedAt = stamp(60)
        let now = lastSetCompletedAt.addingTimeInterval(2 * 3_600) // 2h idle, past the threshold
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: lastSetCompletedAt, now: now
        )
        let pauses = normalized?.closedPauseIntervals(at: now) ?? []

        let nextSetCompletedAt = now.addingTimeInterval(30)
        let completions = [stamp(0), lastSetCompletedAt, nextSetCompletedAt]

        let summary = RestTimeAnalytics.summary(completions: completions, pauses: pauses)
        // Only the first gap (0 -> 60s) survives; the idle-spanning gap is excluded.
        #expect(summary?.sampleCount == 1)
        #expect(summary?.averageSeconds == 60)
    }

    /// The round-trip: pause, then resume once activity demonstrably picks back up
    /// (`IdleSessionNormalizer.resumeIfActivityResumed`) closes the pause span at the resuming
    /// set's own `completedAt` — so a gap logged AFTER the resume is a genuine rest gap again and
    /// must be included, while the idle gap itself stays excluded. This is the fix for the
    /// dropped-data bug: left one-directional, the still-open pause span would keep swallowing
    /// every gap logged after the idle too, not just the idle gap.
    @Test("After an idle pause resumes, a gap logged after the resume is included; the idle gap stays excluded")
    func sr_33521510_ak_z5yk_gapAfterIdleResumeIsIncluded() {
        let runningSince = stamp(0)
        let lastSetCompletedAt = stamp(60)
        let idleNow = lastSetCompletedAt.addingTimeInterval(2 * 3_600) // 2h idle, past the threshold
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: lastSetCompletedAt, now: idleNow
        )
        // The athlete comes back and logs another set — the activity that resumes the stopwatch,
        // anchored at that set's own `completedAt`, not `now`.
        let resumeActivity = idleNow.addingTimeInterval(15 * 60)
        let resumed = IdleSessionNormalizer.resumeIfActivityResumed(
            state: normalized, lastActivity: resumeActivity
        )
        #expect(resumed?.isRunning == true)

        // A further set logged 45s after the resuming one — a genuine post-idle rest gap. The day
        // finishes some time after that — `closedPauseIntervals(at:)` is evaluated at THAT later
        // instant (mirroring `finishMetrics`'s own `Date()` read), well after every stamp below,
        // so a still-open span (the bug this guards against) would swallow far more than the idle
        // gap alone.
        let nextSetCompletedAt = resumeActivity.addingTimeInterval(45)
        let finishTime = nextSetCompletedAt.addingTimeInterval(60)
        let completions = [stamp(0), lastSetCompletedAt, resumeActivity, nextSetCompletedAt]
        let pauses = resumed?.closedPauseIntervals(at: finishTime) ?? []

        let summary = RestTimeAnalytics.summary(completions: completions, pauses: pauses)
        // Two gaps survive: (0 -> 60s) and (resumeActivity -> +45s); only the idle-spanning gap
        // (60s -> resumeActivity) is excluded.
        #expect(summary?.sampleCount == 2)
        #expect(summary?.averageSeconds == (60.0 + 45.0) / 2.0)
    }

    /// Mutation check for the test above: with the resume direction never applied (the pause span
    /// left permanently open, only defensively closed at whatever `now` the day eventually
    /// finishes at), BOTH the idle gap and the genuine post-idle rest gap are wrongly swallowed —
    /// the dropped-data failure mode the resume direction exists to prevent.
    @Test("Without the resume direction, the post-idle gap would also be wrongly excluded")
    func sr_33521510_ak_z5yk_withoutResumeDirectionPostIdleGapWronglyExcluded() {
        let runningSince = stamp(0)
        let lastSetCompletedAt = stamp(60)
        let idleNow = lastSetCompletedAt.addingTimeInterval(2 * 3_600)
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 0, runningSince: runningSince)

        let normalized = IdleSessionNormalizer.normalize(
            state: state, lastActivity: lastSetCompletedAt, now: idleNow
        )
        // No `resumeIfActivityResumed` call — the pause span stays open.
        let resumeActivity = idleNow.addingTimeInterval(15 * 60)
        let nextSetCompletedAt = resumeActivity.addingTimeInterval(45)
        let finishTime = nextSetCompletedAt.addingTimeInterval(60)

        let completions = [stamp(0), lastSetCompletedAt, resumeActivity, nextSetCompletedAt]
        let pauses = normalized?.closedPauseIntervals(at: finishTime) ?? []

        let summary = RestTimeAnalytics.summary(completions: completions, pauses: pauses)
        #expect(summary?.sampleCount == 1)
        #expect(summary?.averageSeconds == 60)
    }
}
