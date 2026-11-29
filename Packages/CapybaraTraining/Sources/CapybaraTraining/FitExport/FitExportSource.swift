import Foundation

/// Which builder turns a day into its FIT file: a ride (`RideFitBuilder`, issue #451) or a
/// strength session (`StrengthFitBuilder`, issue #445). One entry point for the share button.
@MainActor
public enum FitExportSource {

    /// The day as a workout; nil while it can't be exported (not completed, no start).
    public static func workout(for day: TrainingDay) -> FitWorkout? {
        day.isCycling ? RideFitBuilder.workout(for: day) : StrengthFitBuilder.workout(for: day)
    }

    /// Whether `workout(for:)` yields a file, without decoding a ride's recording — cheap enough
    /// to ask on every render.
    public static func isAvailable(for day: TrainingDay) -> Bool {
        guard day.isCycling else { return StrengthFitBuilder.workout(for: day) != nil }
        guard day.status == .completed, let result = day.rideResult else { return false }
        return RideFitBuilder.window(of: result) != nil
    }

    public static func fileName(for day: TrainingDay, calendar: Calendar = .current) -> String {
        day.isCycling
            ? RideFitBuilder.fileName(for: day, calendar: calendar)
            : StrengthFitBuilder.fileName(for: day, calendar: calendar)
    }

    /// A per-day unique name for the copy kept in the Claude exchange folder.
    public static func archiveFileName(for day: TrainingDay, calendar: Calendar = .current) -> String {
        day.isCycling
            ? RideFitBuilder.archiveFileName(for: day, calendar: calendar)
            : StrengthFitBuilder.fileName(for: day, calendar: calendar)
    }
}
