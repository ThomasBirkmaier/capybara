import Testing
import Foundation
@testable import CapybaraTraining

/// `CalendarEventWindow`: the pure start/end resolution issue #392's calendar export builds its
/// `EKEvent` from — the `startedAt`/fallback resolution and the rounding/buffer math over it.
@Suite("CalendarEventWindow")
struct CalendarEventWindowTests {

    /// Exactly on a 5-minute mark (300s × 1,000) so rounding-boundary math stays legible.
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

    // MARK: - times(startedAt:latestCompletedAt:durationSeconds:preBuffer:postBuffer:)

    @Test("times is nil when resolvedStart can't resolve a start at all")
    func sr_d6426004_ak_jsxg_timesNilWhenUnresolvable() {
        let times = CalendarEventWindow.times(
            startedAt: nil, latestCompletedAt: nil, durationSeconds: nil,
            preBuffer: 0, postBuffer: 0
        )
        #expect(times == nil)
    }

    @Test("start rounds down within 2:30 of the earlier 5-minute mark, then subtracts preBuffer")
    func sr_d6426004_ak_jsxg_startRoundsDown() {
        let startedAt = onTheMark.addingTimeInterval(120) // 2:00 past the mark
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: nil, durationSeconds: 1,
            preBuffer: 60, postBuffer: 0
        )
        #expect(times?.start == onTheMark.addingTimeInterval(-60))
    }

    @Test("start rounds up at/past 2:30 past the earlier 5-minute mark, then subtracts preBuffer")
    func sr_d6426004_ak_jsxg_startRoundsUp() {
        let startedAt = onTheMark.addingTimeInterval(150) // exactly 2:30 past the mark
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: nil, durationSeconds: 1,
            preBuffer: 60, postBuffer: 0
        )
        #expect(times?.start == onTheMark.addingTimeInterval(300 - 60))
    }

    @Test("end is latestCompletedAt plus postBuffer, left unrounded, when a set was completed")
    func sr_d6426004_ak_jsxg_endUsesCompletedAtPlusPostBuffer() {
        let startedAt = onTheMark
        let completedAt = onTheMark.addingTimeInterval(3_723) // deliberately not a round number
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: completedAt, durationSeconds: 3_723,
            preBuffer: 0, postBuffer: 300
        )
        #expect(times?.end == completedAt.addingTimeInterval(300))
    }

    @Test("end falls back to start plus durationSeconds when nothing carries a completedAt")
    func sr_d6426004_ak_jsxg_endFallsBackToStartPlusDuration() {
        let startedAt = onTheMark
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: nil, durationSeconds: 1_800,
            preBuffer: 0, postBuffer: 300
        )
        // The fallback ignores postBuffer entirely — there is no logged finish moment to buffer
        // past — and is computed from the UNROUNDED/unbuffered start, not the buffered one.
        #expect(times?.end == startedAt.addingTimeInterval(1_800))
    }

    @Test("a fully-resolved window with both buffers produces the expected start and end")
    func sr_d6426004_ak_jsxg_fullyResolvedWindow() {
        let startedAt = onTheMark.addingTimeInterval(60) // 1:00 past the mark, rounds down
        let completedAt = startedAt.addingTimeInterval(2_400)
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: completedAt, durationSeconds: 2_460,
            preBuffer: 300, postBuffer: 600
        )
        #expect(times?.start == onTheMark.addingTimeInterval(-300))
        #expect(times?.end == completedAt.addingTimeInterval(600))
    }

    // MARK: - start <= end invariant (a short session can otherwise violate it)

    @Test("a very short session where rounding pushes start past end clamps end up to start")
    func sr_d6426004_ak_jsxg_shortSessionClampsEndUpToStart() {
        // 10:04:00 started, 10:04:30 completed, no buffers: the start rounds UP to the next
        // 5-minute mark (10:05:00) while the end stays 10:04:30 — without a clamp, end < start.
        let startedAt = onTheMark.addingTimeInterval(240)
        let completedAt = startedAt.addingTimeInterval(30)
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: completedAt, durationSeconds: 30,
            preBuffer: 0, postBuffer: 0
        )
        let expectedStart = onTheMark.addingTimeInterval(300)
        #expect(times?.start == expectedStart)
        #expect(times?.end == expectedStart)
        #expect((times?.end ?? .distantPast) >= (times?.start ?? .distantFuture))
    }

    @Test("a positive postBuffer that already pushes end past the rounded start needs no clamp")
    func sr_d6426004_ak_jsxg_positivePostBufferAlreadyResolvesShortSession() {
        // Same short session as above, but a postBuffer wide enough that the end already clears
        // the rounded-up start unassisted — the clamp must not additionally distort it.
        let startedAt = onTheMark.addingTimeInterval(240)
        let completedAt = startedAt.addingTimeInterval(30)
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: completedAt, durationSeconds: 30,
            preBuffer: 0, postBuffer: 300
        )
        #expect(times?.start == onTheMark.addingTimeInterval(300))
        #expect(times?.end == completedAt.addingTimeInterval(300))
    }

    @Test("a normal-length session is unaffected by the clamp — end stays well past start")
    func sr_d6426004_ak_jsxg_normalLengthSessionUnaffectedByClamp() {
        let startedAt = onTheMark.addingTimeInterval(60) // rounds down to onTheMark
        let completedAt = startedAt.addingTimeInterval(3_600) // an hour later
        let times = CalendarEventWindow.times(
            startedAt: startedAt, latestCompletedAt: completedAt, durationSeconds: 3_600,
            preBuffer: 0, postBuffer: 0
        )
        #expect(times?.start == onTheMark)
        #expect(times?.end == completedAt)
        #expect((times?.end ?? .distantPast) > (times?.start ?? .distantFuture))
    }
}
