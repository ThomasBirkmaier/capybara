import SwiftUI
import CapybaraTraining

// The − / + for the efforts of a planned ride (issue #1144). Which segments are efforts and what a
// tap does is the package's (`RideEfforts`, `RideDayActions.moveEfforts`).

extension RideSessionView {
    /// The efforts of the running ride, or of the plan previewed before the start.
    func efforts(_ segments: [RideSegment]) -> [Int] {
        day.rideEfforts(in: isReady ? segments : day.rideSegmentsAtStart, profile: zoneProfile)
    }

    /// The field at the foot of the screen; the − / + only once the ride has started.
    func nextField(segments: [RideSegment], position: RideTimeline.Position) -> some View {
        RideNextField(
            next: RideEfforts.nextSegment(segments, after: position.index),
            control: isReady ? nil : effortControl(at: position.index),
            profile: zoneProfile, onStep: stepEfforts
        )
    }

    private func effortControl(at index: Int) -> RideEfforts.Control? {
        RideEfforts.control(
            planned: day.rideSegmentsAsPlanned,
            efforts: day.rideEfforts(in: day.rideSegmentsAtStart, profile: zoneProfile),
            changes: day.rideFormChanges, at: index
        )
    }

    /// One tap: the running and every coming effort move, and the trainer follows at once. A tap
    /// right after the app came back counts for nothing, like one on "Skip interval" (#828).
    private func stepEfforts(raise: Bool) {
        let now = Date()
        guard RideSkipGuard.response(at: now, activeSince: activeSince) == .confirm else { return }
        let position = currentPosition(at: now)
        guard !position.isFinished, let control = effortControl(at: position.index),
              let percent = control.percent(raised: raise) else { return }
        // The rider has said how hard they want it, so a waiting form hint goes.
        var memory = formAdvice
        memory.pending = nil
        storeFormAdvice(memory)
        RideDayActions.moveEfforts(
            control.affected, to: percent,
            at: (segment: position.index, second: Int(state?.elapsed(at: now) ?? 0)), on: day, context: modelContext
        )
        followNewTargets()
    }
}
