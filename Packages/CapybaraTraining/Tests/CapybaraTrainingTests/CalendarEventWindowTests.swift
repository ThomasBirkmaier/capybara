import Testing
import Foundation
@testable import CapybaraTraining

/// `CalendarEventWindow`: the pure start/end resolution issue #392's calendar export builds its
/// `EKEvent` from — the `startedAt`/fallback resolution and the window built from it.
@Suite("CalendarEventWindow")
struct CalendarEventWindowTests {

    /// A round reference instant so the offsets below stay legible.
    private let onTheMark = Date(timeIntervalSinceReferenceDate: 300_000)

    // MARK: - resolvedStart

    @Test("resolvedStart prefers startedAt when present, ignoring the fallback inputs entirely")
    func sr_d6426004_ak_jsxg_resolvedStartPrefersStartedAt() {
        let resolved = CalendarEventWindow.resolvedStart(
            startedAt: onTheMark, latestCompletedAt: onTheMark.addingTimeInterval(9_999), durationSeconds: 1
        )
        #expect(resolved == onTheMark)
    }

    @Test("resolvedStart falls back to latestCompletedAt minus durationSeconds when startedAt is nil")
    func sr_d6426004_ak_jsxg_resolvedStartFallsBackToCompletedMinusDuration() {
        let completedAt = onTheMark.addingTimeInterval(3_600)
        let resolved = CalendarEventWindow.resolvedStart(
            startedAt: nil, latestCompletedAt: completedAt, durationSeconds: 1_200
        )
        #expect(resolved == completedAt.addingTimeInterval(-1_200))
    }

    @Test("resolvedStart is nil when startedAt is nil and either fallback input is missing")
    func sr_d6426004_ak_jsxg_resolvedStartNilWhenFallbackIncomplete() {
        #expect(CalendarEventWindow.resolvedStart(
            startedAt: nil, latestCompletedAt: nil, durationSeconds: 1_200
        ) == nil)
        #expect(CalendarEventWindow.resolvedStart(
            startedAt: nil, latestCompletedAt: onTheMark, durationSeconds: nil
        ) == nil)
        #expect(CalendarEventWindow.resolvedStart(
            startedAt: nil, latestCompletedAt: nil, durationSeconds: nil
        ) == nil)
    }

    // MARK: - times(startedAt:latestCompletedAt:durationSeconds:)

    @Test("times is nil when resolvedStart can't resolve a start at all")
    func sr_d6426004_ak_jsxg_timesNilWhenUnresolvable() {
        #expect(CalendarEventWindow.times(startedAt: nil, latestCompletedAt: nil, durationSeconds: nil) == nil)
    }

    @Test("start is the moment Start was pressed, to the second — never rounded")
    func sr_d6426004_ak_jsxg_startIsExactStartedAt() {
        let startedAt = onTheMark.addingTimeInterval(137) // 2:17 past the mark
        let times = CalendarEventWindow.times(startedAt: startedAt, latestCompletedAt: nil, durationSeconds: 1)
        #expect(times?.start == startedAt)
    }

    @Test("a 47:13 session from Start to the last set shows exactly 47:13")
    func sr_d6426004_ak_jsxg_windowIsTheRealDuration() {
        let startedAt = onTheMark.addingTimeInterval(163) // 2:43 past the mark, not on any mark
        let lastSet = startedAt.addingTimeInterval(47 * 60 + 13)
        // A stopwatch duration that differs (pauses left out) must not change the window.
        let times = CalendarEventWindow.times(startedAt: startedAt, latestCompletedAt: lastSet, durationSeconds: 3_600)
        #expect(times?.start == startedAt)
        #expect(times?.end == lastSet)
    }

    @Test("end falls back to start plus durationSeconds when nothing carries a completedAt")
    func sr_d6426004_ak_jsxg_endFallsBackToStartPlusDuration() {
        let times = CalendarEventWindow.times(startedAt: onTheMark, latestCompletedAt: nil, durationSeconds: 1_800)
        #expect(times?.end == onTheMark.addingTimeInterval(1_800))
    }

    @Test("an old day without startedAt runs from last set minus duration to the last set")
    func sr_d6426004_ak_jsxg_fallbackWindow() {
        let lastSet = onTheMark.addingTimeInterval(3_723)
        let times = CalendarEventWindow.times(startedAt: nil, latestCompletedAt: lastSet, durationSeconds: 2_460)
        #expect(times?.start == lastSet.addingTimeInterval(-2_460))
        #expect(times?.end == lastSet)
    }

    @Test("a last set stamped before the start clamps the end up to the start")
    func sr_d6426004_ak_jsxg_endBeforeStartClampsEndUpToStart() {
        // A take-over can re-arm (and stamp) the start after the first sets were logged.
        let startedAt = onTheMark.addingTimeInterval(240)
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: startedAt.addingTimeInterval(-30), durationSeconds: 30
        )
        #expect(times?.start == startedAt)
        #expect(times?.end == startedAt)
    }
}
