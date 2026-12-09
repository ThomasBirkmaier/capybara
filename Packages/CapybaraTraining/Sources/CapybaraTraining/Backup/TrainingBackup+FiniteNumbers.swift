import Foundation
import OSLog

/// Code review E6: a backup may carry a number JSON has no literal for (NaN, infinite), written
/// as a string so one broken value doesn't make the whole backup unreadable. Read back as it was,
/// it would reach the screens' `Int(x.rounded())` conversions and stop the app on every open.
/// So a backup read from a file gets a 0 for a required number and nothing for an optional one.
nonisolated extension TrainingBackup {

    /// Replaces every non-finite number of the backup's records and settings; returns how many.
    mutating func replaceNonFiniteNumbers() -> Int {
        var replaced = 0
        func zeroIfNotFinite(_ value: inout Double) {
            if !value.isFinite { value = 0; replaced += 1 }
        }
        func nilIfNotFinite(_ value: inout Double?) {
            if let number = value, !number.isFinite { value = nil; replaced += 1 }
        }
        for index in exercises.indices {
            nilIfNotFinite(&exercises[index].oneRMFactor)
            nilIfNotFinite(&exercises[index].strainFactor)
            nilIfNotFinite(&exercises[index].weightStepKg)
        }
        for index in days.indices {
            nilIfNotFinite(&days[index].durationSeconds)
            nilIfNotFinite(&days[index].averageSetGapSeconds)
            nilIfNotFinite(&days[index].timeToFirstSetSeconds)
        }
        for index in plannedExercises.indices {
            zeroIfNotFinite(&plannedExercises[index].targetRPE)
            nilIfNotFinite(&plannedExercises[index].plannedWeightManual)
            nilIfNotFinite(&plannedExercises[index].plannedDurationManual)
        }
        for index in loggedSets.indices {
            zeroIfNotFinite(&loggedSets[index].weight)
            nilIfNotFinite(&loggedSets[index].rpe)
            nilIfNotFinite(&loggedSets[index].durationSeconds)
        }
        if var list = activities {
            for index in list.indices {
                zeroIfNotFinite(&list[index].elapsedSeconds)
                nilIfNotFinite(&list[index].movingSeconds)
                nilIfNotFinite(&list[index].distanceMeters)
                nilIfNotFinite(&list[index].ascentMeters)
            }
            activities = list
        }
        if var values = settings {
            nilIfNotFinite(&values.weightStepKg)
            nilIfNotFinite(&values.weightStepLb)
            nilIfNotFinite(&values.calendarTravelTimeMinutes)
            settings = values
        }
        if replaced > 0 {
            Logger.persistence.error("Backup read with \(replaced) non-finite numbers, replaced")
        }
        return replaced
    }
}
