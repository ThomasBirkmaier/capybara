import Foundation

/// How much a plan file may hold (issue #892, review L28). Claude never writes plans near these,
/// but the app reads whatever file lies in the folder or is opened, and imports every entry it
/// validates as a model: a hand-made day with a hundred thousand exercises would hang the import.
/// Checked first, so such a file is refused before the rest of the rules walk it.
nonisolated public enum InterchangePlanLimits {
    /// Training days across the whole file (decades of history fit).
    public static let days = 10_000
    public static let exercisesPerDay = 50
    public static let setsPerExercise = 50
    /// Code review re-check (L28): the lists beside the days. A library holds about 200 exercises
    /// and 60 rides; a plan adds a handful.
    public static let newExercises = 500
    public static let rideTemplates = 200
    public static let exerciseAdjustments = 1_000
    /// One ride's or ride template's segments (a long interval session has about 60).
    public static let segmentsPerRide = 300

    /// One error when the file holds more days, a day more exercises or an exercise more sets
    /// than these limits, or more new exercises, ride templates, adjustments or segments of one
    /// ride; nil when it fits. `days` holds each day's exercises as their set counts, `segments`
    /// each ride's and template's segment count.
    public static func oversized(
        _ days: [[Int]], newExercises: Int = 0, rideTemplates: Int = 0, adjustments: Int = 0,
        segments: [Int] = []
    ) -> InterchangePlanIssue? {
        if let issue = oversizedLists(
            newExercises: newExercises, rideTemplates: rideTemplates, adjustments: adjustments, segments: segments
        ) {
            return issue
        }
        if days.count > Self.days {
            return .error(.tooManyEntries, path: "", "The file holds \(days.count) days; at most \(Self.days).")
        }
        if let most = days.map(\.count).max(), most > exercisesPerDay {
            return .error(
                .tooManyEntries, path: "", "A day holds \(most) exercises; at most \(exercisesPerDay)."
            )
        }
        if let most = days.flatMap({ $0 }).max(), most > setsPerExercise {
            return .error(.tooManyEntries, path: "", "An exercise holds \(most) sets; at most \(setsPerExercise).")
        }
        return nil
    }

    private static func oversizedLists(
        newExercises: Int, rideTemplates: Int, adjustments: Int, segments: [Int]
    ) -> InterchangePlanIssue? {
        let lists = [
            (newExercises, Self.newExercises, "new exercises"),
            (rideTemplates, Self.rideTemplates, "ride templates"),
            (adjustments, exerciseAdjustments, "exercise adjustments")
        ]
        for (count, limit, name) in lists where count > limit {
            return .error(.tooManyEntries, path: "", "The file holds \(count) \(name); at most \(limit).")
        }
        if let most = segments.max(), most > segmentsPerRide {
            return .error(.tooManyEntries, path: "", "A ride holds \(most) segments; at most \(segmentsPerRide).")
        }
        return nil
    }
}
