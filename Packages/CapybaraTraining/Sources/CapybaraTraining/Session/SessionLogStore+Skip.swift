import Foundation
import SwiftData

// MARK: - Skipping missed days from Today (issue #1099)

extension SessionLogStore {
    /// What a skip clears on a day (`skip`, `RideDayActions.skip`) and, through the coordinator,
    /// outside the store (the day's own stopwatch and staged draft), taken just before it, so
    /// Today's "Undo" can put the day back as it was. Today skips without a question and offers
    /// the undo for a few seconds instead.
    public struct SkippedDay: Equatable, Sendable {
        public let dayID: UUID
        let startedAt: Date?
        let durationSeconds: Double?
        let timeToFirstSetSeconds: Double?
        let averageSetGapSeconds: Double?
        let setGapSampleCount: Int?
        /// The day's own stopwatch, which the skip let go of.
        let stopwatch: ActiveWorkoutState?
        /// The values staged on its open sets, which the skip dropped.
        let draft: TrainingSessionModel.Draft?

        public init(
            before day: TrainingDay, stopwatch: ActiveWorkoutState? = nil, draft: TrainingSessionModel.Draft? = nil
        ) {
            dayID = day.id
            startedAt = day.startedAt
            durationSeconds = day.durationSeconds
            timeToFirstSetSeconds = day.timeToFirstSetSeconds
            averageSetGapSeconds = day.averageSetGapSeconds
            setGapSampleCount = day.setGapSampleCount
            self.stopwatch = stopwatch
            self.draft = draft
        }
    }

    /// Takes a skip back: the day is planned again, with the start, duration and finish figures
    /// the skip cleared. Only a day that is still skipped changes; one reopened or trained since
    /// stays as it is. Logged sets never went, so they need nothing. False when nothing changed.
    @discardableResult
    public static func undoSkip(_ skipped: SkippedDay, on day: TrainingDay, context: ModelContext) -> Bool {
        guard day.id == skipped.dayID, day.status == .skipped else { return false }
        day.status = .planned
        day.startedAt = skipped.startedAt
        day.durationSeconds = skipped.durationSeconds
        day.timeToFirstSetSeconds = skipped.timeToFirstSetSeconds
        day.averageSetGapSeconds = skipped.averageSetGapSeconds
        day.setGapSampleCount = skipped.setGapSampleCount
        context.saveChanges()
        return true
    }
}

extension TrainingDay {
    /// Whether Today offers "Skip" for this day, alone or in "Skip all" (issue #1099): a planned
    /// day, but not a ride already under way, which skips from its own screen, where it is asked
    /// first, so its recording is never left behind.
    public var skipsFromToday: Bool {
        status == .planned && !(isCycling && startedAt != nil)
    }
}

public extension SessionCoordinator {
    /// Today's "Skip" and "Skip all" (issue #1099), without a question: skips each of `days`
    /// that Today may skip (`skipsFromToday`), a strength day through its session
    /// (`StrengthSessionFlow.skip`, which lets go of its own stopwatch and draft) and a ride
    /// through `skipRide`. Returns what "Undo" needs, in the order of `days`, the stopwatch and
    /// draft included.
    func skipFromToday(_ days: [TrainingDay], in ctx: SessionContext) -> [SessionLogStore.SkippedDay] {
        var skipped: [SessionLogStore.SkippedDay] = []
        for day in days where day.skipsFromToday {
            let before = SessionLogStore.SkippedDay(
                before: day, stopwatch: stopwatch(of: day.id), draft: drafts.load(dayID: day.id)
            )
            if day.isCycling {
                skipRide(day)
            } else {
                strength(day, store: SessionLogStore(), in: ctx, isReadOnly: false).skip()
            }
            skipped.append(before)
        }
        return skipped
    }

    /// Today's "Undo" after a skip: puts back each day of `skipped` that is still skipped
    /// (`SessionLogStore.undoSkip`), with its stopwatch where the slot is still free or its own
    /// (`WorkoutStopwatchSlot.canClaim`, so another day's time is never replaced) and its staged
    /// draft where none was staged since. Returns how many came back.
    @discardableResult
    func undoSkipFromToday(_ skipped: [SessionLogStore.SkippedDay]) -> Int {
        var restored = 0
        for entry in skipped {
            guard let day = try? Self.day(id: entry.dayID, in: context),
                  SessionLogStore.undoSkip(entry, on: day, context: context) else { continue }
            restored += 1
            if let stopwatch = entry.stopwatch,
               WorkoutStopwatchSlot.canClaim(storedDayID: slots.workout?.dayId, forDayID: day.id) {
                slots.workoutRaw = stopwatch.encoded()
            }
            if let draft = entry.draft, drafts.load(dayID: day.id) == nil {
                drafts.save(draft, dayID: day.id)
            }
        }
        return restored
    }
}
