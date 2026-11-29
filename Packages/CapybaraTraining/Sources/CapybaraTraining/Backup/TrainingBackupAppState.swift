import Foundation

/// Issue #637: the app state a backup carries beside the store — the training settings and
/// which one-time data fixes had run — and how a restore puts it back. The keys belong to the
/// app; this only maps them, so it can be tested against any `UserDefaults`.
nonisolated public enum TrainingBackupAppState {

    /// The `UserDefaults` keys of the values in `TrainingBackup.Settings`.
    public struct SettingKeys: Sendable {
        public var unitSystem: String
        public var weightStepKg: String
        public var weightStepLb: String
        public var restTimerSound: String
        public var restDurations: String
        public var calendarTravelTimeMinutes: String
        public var calendarStrengthStartMinute: String
        public var calendarRideStartMinute: String
        public var freeRideLastErgWatts: String

        public init(
            unitSystem: String, weightStepKg: String, weightStepLb: String, restTimerSound: String,
            restDurations: String, calendarTravelTimeMinutes: String, calendarStrengthStartMinute: String,
            calendarRideStartMinute: String, freeRideLastErgWatts: String
        ) {
            self.unitSystem = unitSystem
            self.weightStepKg = weightStepKg
            self.weightStepLb = weightStepLb
            self.restTimerSound = restTimerSound
            self.restDurations = restDurations
            self.calendarTravelTimeMinutes = calendarTravelTimeMinutes
            self.calendarStrengthStartMinute = calendarStrengthStartMinute
            self.calendarRideStartMinute = calendarRideStartMinute
            self.freeRideLastErgWatts = freeRideLastErgWatts
        }
    }

    /// The settings stored in `defaults`; a value never set there stays nil.
    public static func settings(from defaults: UserDefaults, keys: SettingKeys) -> TrainingBackup.Settings {
        func number(_ key: String) -> NSNumber? { defaults.object(forKey: key) as? NSNumber }
        return TrainingBackup.Settings(
            unitSystem: defaults.string(forKey: keys.unitSystem),
            weightStepKg: number(keys.weightStepKg)?.doubleValue,
            weightStepLb: number(keys.weightStepLb)?.doubleValue,
            restTimerSound: number(keys.restTimerSound)?.boolValue,
            restDurations: defaults.string(forKey: keys.restDurations),
            calendarTravelTimeMinutes: number(keys.calendarTravelTimeMinutes)?.doubleValue,
            calendarStrengthStartMinute: number(keys.calendarStrengthStartMinute)?.intValue,
            calendarRideStartMinute: number(keys.calendarRideStartMinute)?.intValue,
            freeRideLastErgWatts: number(keys.freeRideLastErgWatts)?.intValue
        )
    }

    /// Writes every value `settings` holds into `defaults` and leaves the others alone. A unit
    /// this app doesn't know is skipped.
    public static func apply(_ settings: TrainingBackup.Settings, to defaults: UserDefaults, keys: SettingKeys) {
        if let unit = settings.unitSystem, UnitSystem(rawValue: unit) != nil {
            defaults.set(unit, forKey: keys.unitSystem)
        }
        if let value = settings.weightStepKg { defaults.set(value, forKey: keys.weightStepKg) }
        if let value = settings.weightStepLb { defaults.set(value, forKey: keys.weightStepLb) }
        if let value = settings.restTimerSound { defaults.set(value, forKey: keys.restTimerSound) }
        if let value = settings.restDurations { defaults.set(value, forKey: keys.restDurations) }
        if let value = settings.calendarTravelTimeMinutes {
            defaults.set(value, forKey: keys.calendarTravelTimeMinutes)
        }
        if let value = settings.calendarStrengthStartMinute {
            defaults.set(value, forKey: keys.calendarStrengthStartMinute)
        }
        if let value = settings.calendarRideStartMinute { defaults.set(value, forKey: keys.calendarRideStartMinute) }
        if let value = settings.freeRideLastErgWatts { defaults.set(value, forKey: keys.freeRideLastErgWatts) }
    }

    /// The flag of each of the app's one-time data fixes (`known`, by key) after a restore of
    /// data on which `applied` had run: stamped exactly when the restored data had it, so the
    /// fixes it lacks run next. A backup from before issue #637 (`applied` nil) counts as having
    /// run `precedingBackups`, the fixes older than backups themselves.
    public static func dataFixFlags(
        afterRestoring applied: [String]?, known: [String], precedingBackups: Set<String>
    ) -> [String: Bool] {
        let done = applied.map { Set($0) } ?? precedingBackups
        return Dictionary(known.map { ($0, done.contains($0)) }) { first, _ in first }
    }
}
