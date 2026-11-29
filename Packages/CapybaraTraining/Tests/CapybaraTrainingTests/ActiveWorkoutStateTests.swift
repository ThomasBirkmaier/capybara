import Testing
import Foundation
@testable import CapybaraTraining

/// `ActiveWorkoutState`: JSON round-trip through the `@AppStorage` string encoding, decode
/// robustness against empty/invalid/mismatched-shape/legacy input, and the pause/resume math
/// behind the minimized-session peek bar (issue #178).
@Suite("ActiveWorkoutState")
struct ActiveWorkoutStateTests {

    @Test("Encoding then decoding round-trips to an equal value")
    func sr_47f14f24_ak_jt1m_roundTrips() {
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        #expect(ActiveWorkoutState.decode(state.encoded()) == state)
    }

    @Test("Decoding an empty string yields nil")
    func sr_47f14f24_ak_jt1m_decodeEmptyStringYieldsNil() {
        #expect(ActiveWorkoutState.decode("") == nil)
    }

    @Test("Decoding non-JSON text yields nil")
    func sr_47f14f24_ak_jt1m_decodeNonJSONYieldsNil() {
        #expect(ActiveWorkoutState.decode("not json") == nil)
    }

    @Test("Decoding an empty JSON object yields nil")
    func sr_47f14f24_ak_jt1m_decodeEmptyObjectYieldsNil() {
        #expect(ActiveWorkoutState.decode("{}") == nil)
    }

    @Test("Decoding a JSON object with a mismatched field type yields nil")
    func sr_47f14f24_ak_jt1m_decodeMismatchedShapeYieldsNil() {
        #expect(ActiveWorkoutState.decode("{\"dayId\":123}") == nil)
    }

    @Test("storageKey matches the UserDefaults key used by the app")
    func sr_47f14f24_ak_jt1m_storageKeyMatchesExpectedValue() {
        #expect(ActiveWorkoutState.storageKey == "activeWorkoutSession")
    }

    // MARK: - Legacy decode (pre-#178 shape: { dayId, startedAt })

    @Test("Decoding the legacy { dayId, startedAt } shape yields a running state with continuity")
    func sr_47f14f24_ak_jt1m_decodeLegacyShapeYieldsRunning() throws {
        let dayId = UUID()
        // `startedAt` here matches Foundation's default (`.deferredToDate`) encoding, the
        // strategy both the legacy and current `encoded()`/`decode(_:)` use.
        let startedAt = Date().addingTimeInterval(-45)
        let legacyJSON = """
        {"dayId":"\(dayId.uuidString)","startedAt":\(startedAt.timeIntervalSinceReferenceDate)}
        """

        let decoded = try #require(ActiveWorkoutState.decode(legacyJSON))

        #expect(decoded.dayId == dayId)
        #expect(decoded.isRunning)
        #expect(decoded.accumulated == 0)
        let now = Date()
        #expect(abs(decoded.elapsed(at: now) - now.timeIntervalSince(startedAt)) < 0.001)
    }

    // MARK: - elapsed(at:)

    @Test("elapsed(at:) while running is accumulated plus the live segment")
    func sr_47f14f24_ak_rygp_elapsedWhileRunning() {
        let now = Date()
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 60, runningSince: now.addingTimeInterval(-10))
        #expect(abs(state.elapsed(at: now) - 70) < 0.001)
    }

    @Test("elapsed(at:) while paused is just the accumulated total")
    func sr_47f14f24_ak_rygp_elapsedWhilePaused() {
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 42, runningSince: nil)
        #expect(state.elapsed(at: Date()) == 42)
    }

    // MARK: - paused(at:) / resumed(at:)

    @Test("paused(at:) freezes the live segment into accumulated and clears runningSince")
    func sr_47f14f24_ak_rygp_pausedFreezesElapsed() {
        let startedAt = Date().addingTimeInterval(-60)
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let now = startedAt.addingTimeInterval(60)

        let paused = state.paused(at: now)

        #expect(!paused.isRunning)
        #expect(abs(paused.accumulated - 60) < 0.001)
        #expect(paused.elapsed(at: now.addingTimeInterval(30)) == paused.accumulated)
    }

    @Test("Pausing an already-paused state is stable (no-op)")
    func sr_47f14f24_ak_rygp_pausingAlreadyPausedIsStable() {
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 30, runningSince: nil)
        #expect(state.paused(at: Date()) == state)
    }

    @Test("resumed(at:) re-anchors a running segment, keeping accumulated as-is")
    func sr_47f14f24_ak_rygp_resumedReanchors() {
        let now = Date()
        let state = ActiveWorkoutState(dayId: UUID(), accumulated: 30, runningSince: nil)

        let resumed = state.resumed(at: now)

        #expect(resumed.isRunning)
        #expect(resumed.accumulated == 30)
        #expect(abs(resumed.elapsed(at: now) - 30) < 0.001)
    }

    @Test("Resuming an already-running state is stable (no-op)")
    func sr_47f14f24_ak_rygp_resumingAlreadyRunningIsStable() {
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        #expect(state.resumed(at: Date()) == state)
    }

    @Test("A run/pause/resume cycle accumulates elapsed time across the pause")
    func sr_47f14f24_ak_rygp_runPauseResumeAccumulates() {
        let start = Date()
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: start)

        // Runs for 60s, then pauses.
        let pausedAt = start.addingTimeInterval(60)
        let paused = running.paused(at: pausedAt)
        #expect(abs(paused.accumulated - 60) < 0.001)

        // Sits paused for 30s (elapsed doesn't move while paused), then resumes.
        let resumedAt = pausedAt.addingTimeInterval(30)
        let resumed = paused.resumed(at: resumedAt)

        // Runs another 10s.
        let finalNow = resumedAt.addingTimeInterval(10)
        #expect(abs(resumed.elapsed(at: finalNow) - 70) < 0.001)
    }

    // MARK: - firstSetElapsed (issue #268)

    @Test("Encoding then decoding a state with firstSetElapsed round-trips to an equal value")
    func sr_47f14f24_ak_wy7s_firstSetElapsedRoundTrips() {
        var state = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date())
        state.firstSetElapsed = 42
        #expect(ActiveWorkoutState.decode(state.encoded()) == state)
    }

    @Test("Decoding the legacy { dayId, startedAt } shape yields firstSetElapsed == nil")
    func sr_47f14f24_ak_wy7s_decodeLegacyShapeYieldsNilFirstSetElapsed() throws {
        let dayId = UUID()
        let startedAt = Date().addingTimeInterval(-45)
        let legacyJSON = """
        {"dayId":"\(dayId.uuidString)","startedAt":\(startedAt.timeIntervalSinceReferenceDate)}
        """

        let decoded = try #require(ActiveWorkoutState.decode(legacyJSON))

        #expect(decoded.firstSetElapsed == nil)
    }

    @Test("Decoding a current-shape payload without the firstSetElapsed key yields nil")
    func sr_47f14f24_ak_wy7s_decodeCurrentShapeWithoutFirstSetElapsedKeyYieldsNil() throws {
        let dayId = UUID()
        let startedAt = Date()
        let json = """
        {"dayId":"\(dayId.uuidString)","accumulated":30,\
        "runningSince":\(startedAt.timeIntervalSinceReferenceDate)}
        """

        let decoded = try #require(ActiveWorkoutState.decode(json))

        #expect(decoded.dayId == dayId)
        #expect(decoded.accumulated == 30)
        #expect(decoded.firstSetElapsed == nil)
    }

    @Test("markingFirstSet(at:) stamps the pause-aware elapsed time")
    func sr_47f14f24_ak_wy7s_markingFirstSetStampsElapsed() {
        let state = ActiveWorkoutState(
            dayId: UUID(), accumulated: 100, runningSince: Date().addingTimeInterval(-50)
        )
        let now = Date()

        let marked = state.markingFirstSet(at: now)

        #expect(marked.firstSetElapsed != nil)
        if let firstSetElapsed = marked.firstSetElapsed {
            #expect(abs(firstSetElapsed - 150) < 0.001)
        }
    }

    @Test("markingFirstSet(at:) is idempotent — a later call keeps the first value")
    func sr_47f14f24_ak_wy7s_markingFirstSetIsIdempotent() {
        let state = ActiveWorkoutState(
            dayId: UUID(), accumulated: 100, runningSince: Date().addingTimeInterval(-50)
        )
        let now = Date()
        let marked = state.markingFirstSet(at: now)

        let markedAgain = marked.markingFirstSet(at: now.addingTimeInterval(60))

        #expect(markedAgain.firstSetElapsed == marked.firstSetElapsed)
    }

    // MARK: - pauses (issue #269)

    @Test("paused(at:) records a new open pause span")
    func sr_47f14f24_ak_pw9x_pausedRecordsOpenSpan() {
        let startedAt = Date().addingTimeInterval(-60)
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let now = startedAt.addingTimeInterval(60)

        let paused = state.paused(at: now)

        #expect(paused.pauses.count == 1)
        #expect(paused.pauses.first?.start == now)
        #expect(paused.pauses.first?.end == nil)
    }

    @Test("resumed(at:) closes the open pause span")
    func sr_47f14f24_ak_pw9x_resumedClosesOpenSpan() {
        let startedAt = Date().addingTimeInterval(-60)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let pausedAt = startedAt.addingTimeInterval(60)
        let paused = running.paused(at: pausedAt)
        let resumedAt = pausedAt.addingTimeInterval(30)

        let resumed = paused.resumed(at: resumedAt)

        #expect(resumed.pauses.count == 1)
        #expect(resumed.pauses.first?.start == pausedAt)
        #expect(resumed.pauses.first?.end == resumedAt)
    }

    @Test("Pausing an already-paused state does not duplicate or corrupt spans")
    func sr_47f14f24_ak_pw9x_doublePauseDoesNotDuplicateSpans() {
        let startedAt = Date().addingTimeInterval(-60)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let paused = running.paused(at: startedAt.addingTimeInterval(60))

        let pausedAgain = paused.paused(at: startedAt.addingTimeInterval(90))

        #expect(pausedAgain == paused)
        #expect(pausedAgain.pauses.count == 1)
    }

    @Test("Resuming an already-running state does not duplicate or corrupt spans")
    func sr_47f14f24_ak_pw9x_doubleResumeDoesNotDuplicateSpans() {
        let startedAt = Date().addingTimeInterval(-60)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let paused = running.paused(at: startedAt.addingTimeInterval(60))
        let resumed = paused.resumed(at: startedAt.addingTimeInterval(90))

        let resumedAgain = resumed.resumed(at: startedAt.addingTimeInterval(120))

        #expect(resumedAgain == resumed)
        #expect(resumedAgain.pauses.count == 1)
    }

    @Test("A legacy { dayId, startedAt } payload decodes with pauses == []")
    func sr_47f14f24_ak_jt1m_legacyPayloadDecodesWithEmptyPauses() throws {
        let dayId = UUID()
        let startedAt = Date().addingTimeInterval(-45)
        let legacyJSON = """
        {"dayId":"\(dayId.uuidString)","startedAt":\(startedAt.timeIntervalSinceReferenceDate)}
        """

        let decoded = try #require(ActiveWorkoutState.decode(legacyJSON))

        #expect(decoded.pauses == [])
    }

    @Test("A current-shape payload without the pauses key decodes with pauses == []")
    func sr_47f14f24_ak_jt1m_currentShapeWithoutPausesKeyDecodesWithEmptyPauses() throws {
        let dayId = UUID()
        let startedAt = Date()
        let json = """
        {"dayId":"\(dayId.uuidString)","accumulated":30,\
        "runningSince":\(startedAt.timeIntervalSinceReferenceDate)}
        """

        let decoded = try #require(ActiveWorkoutState.decode(json))

        #expect(decoded.pauses == [])
    }

    @Test("Encoding then decoding a state with pause spans round-trips to an equal value")
    func sr_47f14f24_ak_pw9x_pausesRoundTrip() {
        let startedAt = Date().addingTimeInterval(-120)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let paused = running.paused(at: startedAt.addingTimeInterval(60))

        #expect(ActiveWorkoutState.decode(paused.encoded()) == paused)
    }

    @Test("closedPauseIntervals(at:) closes an open span at now")
    func sr_47f14f24_ak_pw9x_closedPauseIntervalsClosesOpenSpanAtNow() {
        let startedAt = Date().addingTimeInterval(-60)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let pausedAt = startedAt.addingTimeInterval(60)
        let paused = running.paused(at: pausedAt)
        let now = pausedAt.addingTimeInterval(30)

        let intervals = paused.closedPauseIntervals(at: now)

        #expect(intervals.count == 1)
        #expect(intervals.first?.start == pausedAt)
        #expect(intervals.first?.end == now)
    }

    @Test("closedPauseIntervals(at:) returns every already-closed span unchanged")
    func sr_47f14f24_ak_pw9x_closedPauseIntervalsReturnsClosedSpansUnchanged() {
        let startedAt = Date().addingTimeInterval(-120)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: startedAt)
        let pausedAt = startedAt.addingTimeInterval(60)
        let paused = running.paused(at: pausedAt)
        let resumedAt = pausedAt.addingTimeInterval(30)
        let resumed = paused.resumed(at: resumedAt)

        let intervals = resumed.closedPauseIntervals(at: resumedAt.addingTimeInterval(500))

        #expect(intervals.count == 1)
        #expect(intervals.first?.start == pausedAt)
        #expect(intervals.first?.end == resumedAt)
    }

    @Test("paused(at:) carries firstSetElapsed through")
    func sr_47f14f24_ak_wy7s_pausedCarriesFirstSetElapsedThrough() {
        var state = ActiveWorkoutState.running(dayId: UUID(), startedAt: Date().addingTimeInterval(-60))
        state.firstSetElapsed = 42

        let paused = state.paused(at: Date())

        #expect(paused.firstSetElapsed == 42)
    }

    @Test("resumed(at:) carries firstSetElapsed through")
    func sr_47f14f24_ak_wy7s_resumedCarriesFirstSetElapsedThrough() {
        var state = ActiveWorkoutState(dayId: UUID(), accumulated: 30, runningSince: nil)
        state.firstSetElapsed = 17

        let resumed = state.resumed(at: Date())

        #expect(resumed.firstSetElapsed == 17)
    }

    @Test("The idle-cap marker on a pause span round-trips, and an older payload without it decodes as nil")
    func sr_47f14f24_ak_pw9x_idleCapMarkerRoundTrips() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: start)
            .paused(at: start.addingTimeInterval(60), isIdleCap: true)
        let decoded = ActiveWorkoutState.decode(state.encoded())
        #expect(decoded == state)
        #expect(decoded?.pauses.last?.isIdleCap == true)

        let legacy = #"{"dayId":"\#(UUID().uuidString)","accumulated":5,"pauses":[{"start":0}]}"#
        let legacyState = try #require(ActiveWorkoutState.decode(legacy))
        #expect(legacyState.pauses.count == 1)
        #expect(legacyState.pauses.first?.isIdleCap == nil)
    }

    @Test("Review R-3: a pause by hand is marked, survives encoding, and resuming clears it")
    func sr_47f14f24_ak_pw9x_pausedByHand() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let running = ActiveWorkoutState.running(dayId: UUID(), startedAt: start)
        let leaving = running.paused(at: start.addingTimeInterval(60))
        #expect(!leaving.pausedByHand)
        // Older payloads and states without the mark encode exactly as before.
        #expect(!leaving.encoded().contains("pausedByHand"))

        let byHand = running.paused(at: start.addingTimeInterval(60), byHand: true)
        #expect(byHand.pausedByHand)
        let decoded = try #require(ActiveWorkoutState.decode(byHand.encoded()))
        #expect(decoded == byHand)
        // A redundant pause keeps the mark; resuming clears it.
        #expect(byHand.paused(at: start.addingTimeInterval(70)).pausedByHand)
        #expect(!byHand.resumed(at: start.addingTimeInterval(90)).pausedByHand)
    }
}

/// Review R-14: a jump of the wall clock between two close ticks moves the running anchor.
@Suite("StopwatchClockJump")
struct StopwatchClockJumpTests {
    @Test("A jump moves the anchor so the elapsed time stays; jitter, gaps and pauses don't")
    func sr_47f14f24_ak_k309_clockJump() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let state = ActiveWorkoutState.running(dayId: UUID(), startedAt: start)
        // One second later the wall clock says an hour later (time zone or manual change).
        let jumped = try #require(StopwatchClockJump.corrected(state, wallDelta: 3_601, monotonicDelta: 1))
        #expect(jumped.elapsed(at: start.addingTimeInterval(3_601)) == state.elapsed(at: start.addingTimeInterval(1)))
        // Backwards too.
        let back = try #require(StopwatchClockJump.corrected(state, wallDelta: -59, monotonicDelta: 1))
        #expect(back.elapsed(at: start.addingTimeInterval(-59)) == 1)
        #expect(StopwatchClockJump.corrected(state, wallDelta: 1.6, monotonicDelta: 0.4) == nil)
        #expect(StopwatchClockJump.corrected(state, wallDelta: 600, monotonicDelta: 60) == nil)
        // Pause spans move along, so they stay in step with the ride.
        let paused = state.paused(at: start.addingTimeInterval(10)).resumed(at: start.addingTimeInterval(20))
        let moved = try #require(StopwatchClockJump.corrected(paused, wallDelta: 3_601, monotonicDelta: 1))
        #expect(moved.pauses == [.init(start: start.addingTimeInterval(3_610), end: start.addingTimeInterval(3_620))])
        #expect(StopwatchClockJump.corrected(state.paused(at: start), wallDelta: 3_601, monotonicDelta: 1) == nil)
    }
}
