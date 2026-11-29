import Foundation
import SwiftData

/// Deleting one training session, strength or ride, whatever its status (issue #569): a day
/// planned twice by mistake, a test ride, a session abandoned at once. The day goes with
/// everything it holds — its exercises and logged sets (cascade), a ride's result and recording.
/// Statistics, the Claude export and the backup read the stored days, so they follow by
/// themselves. The athlete's 1RM snapshots stay: adopting one was a decision of its own.
///
/// What lives outside the store — the stopwatch slot, a ride's recording file, a calendar event,
/// the rest timer — is the app's to release; `calendarEventIdentifier` must be read before
/// deleting.
public enum TrainingDayRemoval {

    /// What a delete takes with it, for the confirmation's message.
    nonisolated public enum Loss: Equatable, Sendable {
        /// Only the plan.
        case nothing
        /// This many sets the athlete logged.
        case sets(Int)
        /// A ride that was started, ridden or logged.
        case ride
    }

    @MainActor
    public static func loss(of day: TrainingDay) -> Loss {
        if day.isCycling {
            let rode = day.rideResult != nil || day.startedAt != nil || day.status == .completed
            return rode ? .ride : .nothing
        }
        let logged = day.exercises.flatMap(\.loggedSets).filter(\.holdsRecordedValue).count
        return logged > 0 ? .sets(logged) : .nothing
    }

    /// Deletes `day` and saves. Returns whether the save went through — only then may the caller
    /// release what lives outside the store (stopwatch, recording, calendar event). A failed save
    /// is rolled back, so the day stays as it was.
    @MainActor
    @discardableResult
    public static func delete(_ day: TrainingDay, context: ModelContext) -> Bool {
        // Out of the cycle first, so its `days` doesn't hand out the deleted day before the save.
        day.cycle?.days.removeAll { $0.id == day.id }
        context.delete(day)
        do {
            try context.saveChangesOrThrow()
            return true
        } catch {
            // Undone, so no later save elsewhere commits a delete the caller was told failed.
            context.rollback()
            return false
        }
    }
}
