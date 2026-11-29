import Testing
import Foundation
@testable import CapybaraTraining

@Suite("WorkoutStopwatchSlot")
struct WorkoutStopwatchSlotTests {
    @Test("owns is the bare ownership predicate canClear delegates to (issue #319)")
    func sr_8951dff8_ak_vbxq_ownsOwnershipTable() {
        let mine = UUID(); let other = UUID()
        #expect(WorkoutStopwatchSlot.owns(storedDayID: mine, forDayID: mine))
        #expect(!WorkoutStopwatchSlot.owns(storedDayID: other, forDayID: mine))
        #expect(!WorkoutStopwatchSlot.owns(storedDayID: nil, forDayID: mine))
    }

    @Test("canClear only when the stored slot is this day's")
    func sr_8951dff8_ak_vbxq_canClearOwnershipTable() {
        let mine = UUID(); let other = UUID()
        #expect(WorkoutStopwatchSlot.canClear(storedDayID: mine, forDayID: mine))
        #expect(!WorkoutStopwatchSlot.canClear(storedDayID: other, forDayID: mine))
        #expect(!WorkoutStopwatchSlot.canClear(storedDayID: nil, forDayID: mine))
    }
    @Test("canClaim when the slot is free or already this day's, never another day's")
    func sr_8951dff8_ak_vbxq_canClaimOwnershipTable() {
        let mine = UUID(); let other = UUID()
        #expect(WorkoutStopwatchSlot.canClaim(storedDayID: nil, forDayID: mine))
        #expect(WorkoutStopwatchSlot.canClaim(storedDayID: mine, forDayID: mine))
        #expect(!WorkoutStopwatchSlot.canClaim(storedDayID: other, forDayID: mine))
    }

    @Test("startClaim: free/own-day slot starts freely, a foreign-owned slot needs confirmation (issue #305)")
    func sr_8951dff8_ak_vbxq_startClaimOwnershipTable() {
        let mine = UUID(); let other = UUID()
        #expect(WorkoutStopwatchSlot.startClaim(storedDayID: nil, forDayID: mine) == .startFreely)
        #expect(WorkoutStopwatchSlot.startClaim(storedDayID: mine, forDayID: mine) == .resumeOwnDay)
        #expect(WorkoutStopwatchSlot.startClaim(storedDayID: other, forDayID: mine) == .foreignOwned)
    }

    // MARK: - startWrite (issue #344)

    @Test("startWrite: a free slot (no stored state) writes a fresh running state at `now`")
    func sr_8951dff8_ak_vbxq_startWriteStartsFreelyFromNoState() {
        let dayID = UUID()
        let now = Date()

        let result = WorkoutStopwatchSlot.startWrite(storedState: nil, forDayID: dayID, now: now)

        #expect(result == ActiveWorkoutState.running(dayId: dayID, startedAt: now))
    }

    @Test(
        """
        startWrite: resumeOwnDay resumes the EXISTING stored state in place, preserving whatever \
        elapsed time it had already banked (issue #344 — the case's own "resume in place, \
        nothing foreign to take over" contract)
        """
    )
    func sr_8951dff8_ak_vbxq_startWriteResumesOwnDayPreservingBankedElapsed() throws {
        let dayID = UUID()
        let now = Date()
        // A paused state that already banked 245s — the shape a minimized-then-reopened own-day
        // slot would be in if `.resumeOwnDay` were ever reached.
        let stored = ActiveWorkoutState(dayId: dayID, accumulated: 245, runningSince: nil)

        let result = WorkoutStopwatchSlot.startWrite(storedState: stored, forDayID: dayID, now: now)

        let resumed = try #require(result)
        #expect(resumed.isRunning)
        #expect(resumed.accumulated == 245)
        #expect(abs(resumed.elapsed(at: now) - 245) < 0.001)
    }

    @Test("startWrite: resumeOwnDay on an already-running own-day state is a no-op (resumed(at:) semantics)")
    func sr_8951dff8_ak_vbxq_startWriteResumeOwnDayAlreadyRunningIsNoOp() {
        let dayID = UUID()
        let startedAt = Date().addingTimeInterval(-30)
        let stored = ActiveWorkoutState.running(dayId: dayID, startedAt: startedAt)

        let result = WorkoutStopwatchSlot.startWrite(storedState: stored, forDayID: dayID, now: Date())

        #expect(result == stored)
    }

    @Test("startWrite: a foreign-owned slot writes nothing, leaving the take-over decision to the caller")
    func sr_8951dff8_ak_vbxq_startWriteForeignOwnedWritesNothing() {
        let mine = UUID(); let other = UUID()
        let stored = ActiveWorkoutState(dayId: other, accumulated: 90, runningSince: nil)

        let result = WorkoutStopwatchSlot.startWrite(storedState: stored, forDayID: mine, now: Date())

        #expect(result == nil)
    }

    // MARK: - armOnFirstSet (issue #509)

    @Test("armOnFirstSet: a free slot starts at the first set, resuming time the day banked")
    func sr_8951dff8_ak_v877_armOnFirstSetFreeSlot() {
        let mine = UUID()
        let now = Date()
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: nil, forDayID: mine, bankedSeconds: nil,
                slotHolder: .missing, now: now
            ) == .start(ActiveWorkoutState(dayId: mine, accumulated: 0, runningSince: now))
        )
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: nil, forDayID: mine, bankedSeconds: 600,
                slotHolder: .missing, now: now
            ) == .start(ActiveWorkoutState(dayId: mine, accumulated: 600, runningSince: now))
        )
    }

    @Test("armOnFirstSet: resuming banked time records the time away as a pause")
    func sr_8951dff8_ak_v877_armOnFirstSetResumeRecordsPause() {
        let mine = UUID()
        let now = Date()
        let lastSet = now.addingTimeInterval(-3600)
        let result = WorkoutStopwatchSlot.armOnFirstSet(
            storedState: nil, forDayID: mine, bankedSeconds: 900, lastActivity: lastSet,
            slotHolder: .missing, now: now
        )
        #expect(result == .start(ActiveWorkoutState(
            dayId: mine, accumulated: 900, runningSince: now,
            pauses: [ActiveWorkoutState.PauseSpan(start: lastSet, end: now)]
        )))
        // Without banked time there is nothing to resume and no pause.
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: nil, forDayID: mine, bankedSeconds: nil, lastActivity: lastSet,
                slotHolder: .missing, now: now
            ) == .start(ActiveWorkoutState(dayId: mine, accumulated: 0, runningSince: now))
        )
    }

    @Test("armOnFirstSet: this day's own stopwatch (running or paused) is left as it is")
    func sr_8951dff8_ak_v877_armOnFirstSetOwnSlot() {
        let mine = UUID()
        let paused = ActiveWorkoutState(dayId: mine, accumulated: 120, runningSince: nil)
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: paused, forDayID: mine, bankedSeconds: nil,
                slotHolder: .strengthDay, now: Date()
            ) == .alreadyArmed
        )
    }

    @Test("armOnFirstSet: another strength day is taken over with its time handed back; a ride keeps the slot")
    func sr_8951dff8_ak_v877_armOnFirstSetForeignSlot() {
        let mine = UUID(); let other = UUID()
        let now = Date()
        let foreign = ActiveWorkoutState(dayId: other, accumulated: 900, runningSince: nil)
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: foreign, forDayID: mine, bankedSeconds: nil,
                slotHolder: .strengthDay, now: now
            ) == .takeOver(ActiveWorkoutState(dayId: mine, accumulated: 0, runningSince: now), displaced: foreign)
        )
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: foreign, forDayID: mine, bankedSeconds: nil,
                slotHolder: .ride, now: now
            ) == .leaveForRide
        )
        // A slot pointing at a day that no longer exists is simply replaced.
        #expect(
            WorkoutStopwatchSlot.armOnFirstSet(
                storedState: foreign, forDayID: mine, bankedSeconds: nil,
                slotHolder: .missing, now: now
            ) == .start(ActiveWorkoutState(dayId: mine, accumulated: 0, runningSince: now))
        )
    }
}
