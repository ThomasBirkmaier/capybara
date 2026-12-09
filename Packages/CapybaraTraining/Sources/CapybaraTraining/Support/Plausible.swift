import Foundation

/// Issue #891: the ranges a value read from a file outside the app may take. Readers drop what
/// lies outside (an activity file's point or summary), validators reject it (a plan, a history or
/// log file), so no absurd number reaches the store, the statistics or a whole-number conversion
/// that would stop the app. The limits are far beyond anything a person does; they only keep out
/// damaged and crafted files.
nonisolated public enum Plausible {
    /// Power, also a planned ERG target or range.
    public static let maxWatts = 3_000
    public static let maxHeartRate = 250
    public static let maxCadence = 250
    /// m/s (180 km/h).
    public static let maxSpeed = 50.0
    public static let altitudeMeters: ClosedRange<Double> = -500...9_000
    /// One activity's distance.
    public static let maxDistanceMeters = 2_000_000.0
    public static let maxAscentMeters = 30_000.0
    /// One activity's duration: a week.
    public static let maxActivitySeconds = 7 * 86_400.0
    public static let maxCalories = 50_000
    /// A planned or logged weight, and a 1RM.
    public static let maxKilograms = 1_000.0
    /// A timed set.
    public static let maxHoldSeconds = 3_600.0
    /// One planned ride segment.
    public static let maxSegmentSeconds = 6 * 3_600
    /// One planned ride.
    public static let maxRideSeconds = 24 * 3_600
    /// How far ahead a plan may reach.
    public static let maxPlanYearsAhead = 2

    /// The earliest date a file may give: 1 January 1990 (UTC). Training logged before isn't
    /// expected, and a year like `0224` for `2024` is a typo.
    public static let earliestDate = Date(timeIntervalSince1970: 631_152_000)

    /// Whether `date` lies between `earliestDate` and a day after `now`: the window for anything
    /// that already happened (an activity, a history day).
    public static func isPast(_ date: Date, now: Date) -> Bool {
        date >= earliestDate && date <= now.addingTimeInterval(86_400)
    }

    /// `value` when it is finite and within `range`, else nil.
    public static func value(_ value: Double?, in range: ClosedRange<Double>) -> Double? {
        guard let value, value.isFinite, range.contains(value) else { return nil }
        return value
    }

    /// `value` when it is within `range`, else nil.
    public static func value(_ value: Int?, in range: ClosedRange<Int>) -> Int? {
        guard let value, range.contains(value) else { return nil }
        return value
    }
}

extension Int {
    /// `value` rounded to the nearest whole number, clamped to `Int`'s range instead of stopping
    /// the app like `Int(_:)` does; 0 for NaN (issue #891).
    nonisolated public init(clampingRounded value: Double) {
        if value.isNaN {
            self = 0
        } else if value >= Double(Int.max) {
            self = .max
        } else if value <= Double(Int.min) {
            self = .min
        } else {
            self = Int(value.rounded())
        }
    }
}

extension Int {
    /// `self + other`, held at `Int.max`/`Int.min` instead of overflowing (issue #891: planned
    /// durations from a file are summed).
    nonisolated public func saturatingAdd(_ other: Int) -> Int {
        let (sum, overflow) = addingReportingOverflow(other)
        guard overflow else { return sum }
        return other > 0 ? .max : .min
    }
}
