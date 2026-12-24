import Foundation
import SwiftData

/// Issue #847: a ride recorded before the time in target was judged like the ride screen stored
/// shares of an exact one-value target (nearly 0 % for a ride that showed "on target" all the
/// way). This one-time pass works them out again from each ride's recording. Issue #1059 runs
/// it once more for the partial credit of power seconds just outside the band.
nonisolated public enum RideTimeInTargetRework {

    /// Reworks the time in target of every recorded ride day. Returns `true` when the pass ran to
    /// completion (including "nothing to change") so the caller may stamp its write-once flag;
    /// `false` when the fetch or the save threw. Safe to repeat: the result depends only on the
    /// recording and the plan.
    @MainActor
    @discardableResult
    public static func run(context: ModelContext) -> Bool {
        guard let days = try? context.fetch(FetchDescriptor<TrainingDay>()) else { return false }
        var changed = false
        for day in days where day.rideResultData != nil && day.rideSamplesData != nil {
            guard var result = day.rideResult, result.source == .trainer,
                  let samples = day.rideSamples else { continue }
            if result.reworkTimeInTarget(
                samples, planned: day.effectiveRideSegments, brakeSteps: day.rideFormChanges.filter(\.isBrakeStep),
                effortShifts: day.rideEffortShifts
            ) {
                day.rideResult = result
                changed = true
            }
        }
        guard changed else { return true }
        do {
            try context.saveChangesOrThrow()
            return true
        } catch {
            // Nothing half-done stays pending for a later, unrelated save.
            context.rollback()
            return false
        }
    }
}
