import SwiftUI
import SwiftData
import CapybaraTraining

// MARK: - Current exercise (issue #565)

extension TrainingSessionScreen {
    /// The ids of the day's exercises that still have something to do (not fully logged, not
    /// skipped).
    func openExerciseIDs(in day: TrainingDay) -> Set<UUID> {
        Set(day.sortedExercises.filter { !TrainingSessionModel.isExerciseResolved($0) }.map(\.id))
    }

    /// The exercise the live view shows: the chosen one while it exists, else the first open.
    func currentExerciseID(in day: TrainingDay) -> UUID? {
        let order = day.sortedExercises.map(\.id)
        if let id = scrolledExerciseID, order.contains(id) { return id }
        let open = openExerciseIDs(in: day)
        return TrainingFocus.fallback(order: order, isOpen: { open.contains($0) })
    }

    /// A tap on another exercise: it becomes current, and an exercise left while still open is
    /// remembered as "Back to …".
    func selectExercise(_ exercise: PlannedExercise, in day: TrainingDay) {
        let open = openExerciseIDs(in: day)
        let previous = TrainingFocus.previousAfterSwitch(
            from: currentExerciseID(in: day), to: exercise.id,
            previous: previousExerciseID, isOpen: { open.contains($0) }
        )
        withAnimation(CapyTheme.Motion.move(reduceMotion: reduceMotion)) {
            previousExerciseID = previous
            scrolledExerciseID = exercise.id
        }
        retargetRest(to: exercise, in: day)
    }

    /// A rest running while the athlete switches leads to the new exercise's next set now, on
    /// the lock screen too.
    private func retargetRest(to exercise: PlannedExercise, in day: TrainingDay) {
        guard RestTimerController.shared.runningRest(for: dayID, at: Date()) != nil,
              let target = RestNextSet.target(after: exercise, advanceTo: nil, in: day) else { return }
        RestTimerController.shared.retarget(next: restNextUp(target, day: day))
    }
}
