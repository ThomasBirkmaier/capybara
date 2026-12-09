import Foundation

/// The rules for one **performed** set, shared by the history file (issue #590) and the training
/// log of a hand-filled sheet (issue #589): the measurement its exercise needs (reps or a hold
/// time, kg for loaded work), within the app's limits, and an optional RPE on the app's scale.
extension InterchangePlanValidator.Run {

    /// Checks `set` for `exercise` and records every finding. Returns whether the set carries an
    /// RPE, so the caller can count the sets without one for a single warning.
    @discardableResult
    nonisolated mutating func checkPerformedSet(
        _ set: InterchangeHistoryPlan.PerformedSet,
        exercise: InterchangePlanValidator.ResolvedExercise, path: String
    ) -> Bool {
        let hasRPE = checkPerformedRPE(set.rpe, path: path)
        switch exercise.target {
        case .reps: checkPerformedReps(set, path: path)
        case .time: checkPerformedDuration(set, path: path)
        }
        checkPerformedWeight(set.weight, load: exercise.load, path: path)
        return hasRPE
    }

    /// Optional; when given, within the RPE scale in its steps. Returns whether it was given.
    nonisolated private mutating func checkPerformedRPE(_ rpe: Double?, path: String) -> Bool {
        guard let rpe else { return false }
        let range = InterchangeHistoryValidator.rpeRange
        let steps = rpe / PlanEditor.rpeStep
        if !rpe.isFinite || !range.contains(rpe) || abs(steps - steps.rounded()) > 0.000_001 {
            error(
                .rpeOutOfRange, path,
                "RPE \(rpe) outside \(range.lowerBound)–\(range.upperBound) in steps of \(PlanEditor.rpeStep)."
            )
        }
        return true
    }

    nonisolated private mutating func checkPerformedReps(_ set: InterchangeHistoryPlan.PerformedSet, path: String) {
        let range = InterchangeHistoryValidator.repsRange
        if let reps = set.reps {
            if !range.contains(reps) {
                error(.repsOutOfRange, path, "reps \(reps) outside \(range.lowerBound)–\(range.upperBound).")
            }
        } else {
            error(.repsOutOfRange, path, "\"reps\" is missing.")
        }
        if set.durationSeconds != nil {
            error(.durationNotAllowed, path, "\"durationSeconds\" only applies to timed exercises.")
        }
    }

    nonisolated private mutating func checkPerformedDuration(_ set: InterchangeHistoryPlan.PerformedSet, path: String) {
        if let reps = set.reps, reps != 0 {
            error(.repsNotAllowed, path, "A timed exercise has no reps — give \"durationSeconds\" instead.")
        }
        if let duration = set.durationSeconds {
            if !duration.isFinite || duration <= 0 {
                error(.durationMissing, path, "\"durationSeconds\" must be greater than 0.")
            } else if duration > Plausible.maxHoldSeconds {
                error(.valueTooLarge, path, "\"durationSeconds\" is at most \(Int(Plausible.maxHoldSeconds)).")
            }
        } else {
            error(.durationMissing, path, "A timed exercise needs \"durationSeconds\".")
        }
    }

    /// A loaded set needs its kg (a set without weight would count as skipped in the app).
    nonisolated private mutating func checkPerformedWeight(_ weight: Double?, load: SetLoad, path: String) {
        if let weight, !weight.isFinite || weight < 0 {
            error(.weightNegative, path, "The weight must be 0 kg or more.")
            return
        }
        if let weight, weight > Plausible.maxKilograms {
            error(.valueTooLarge, path, "The weight is at most \(Int(Plausible.maxKilograms)) kg.")
            return
        }
        switch load {
        case .loaded:
            if (weight ?? 0) <= 0 {
                error(.weightMissing, path, "A loaded exercise needs the \"weight\" lifted, in kg.")
            }
        case .bodyweightPlus:
            break // optional added weight, 0 = bodyweight only
        case .bodyweight:
            if let weight, weight != 0 {
                error(.weightNotAllowed, path, "A bodyweight exercise carries no weight — remove \"weight\".")
            }
        }
    }
}
