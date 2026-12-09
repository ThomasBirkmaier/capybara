import Foundation
import CapybaraTraining

/// Issue #637: the training settings the backup carries (`TrainingBackup.Settings`), under the
/// `UserDefaults` keys the screens use; the mapping itself is `TrainingBackupAppState`. Device-
/// bound settings stay out on purpose: the calendar chosen (an EventKit identifier), the paired
/// sensors (Bluetooth identifiers) and the folder bookmarks only mean something on the iPhone
/// that made them.
enum TrainingBackupSettings {

    static let keys = TrainingBackupAppState.SettingKeys(
        unitSystem: WeightUnitPreference.unitStorageKey,
        weightStepKg: TrainingSettingsScreen.weightStepStorageKey,
        weightStepLb: WeightUnitPreference.weightStepLbStorageKey,
        restTimerSound: RestTimerController.soundKey,
        restDurations: RestTimerController.durationsKey,
        // Issue #913: the travel time is gone from the app; its key stays only so the backup
        // format keeps its field and old backups restore unchanged. Nothing reads it.
        calendarTravelTimeMinutes: "calendarTravelTimeBeforeMinutes",
        calendarStrengthStartMinute: CalendarSync.strengthStartStorageKey,
        calendarRideStartMinute: CalendarSync.rideStartStorageKey,
        freeRideLastErgWatts: FreeRideSessionView.lastErgWattsKey
    )

    static func current() -> TrainingBackup.Settings {
        TrainingBackupAppState.settings(from: .standard, keys: keys)
    }

    static func apply(_ settings: TrainingBackup.Settings) {
        TrainingBackupAppState.apply(settings, to: .standard, keys: keys)
    }
}
