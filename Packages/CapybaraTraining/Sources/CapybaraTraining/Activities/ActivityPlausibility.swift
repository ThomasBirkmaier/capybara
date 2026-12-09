import Foundation

/// Issue #891: what of an activity file's content is believable. Every reader's result passes
/// through `sanitized(_:now:)` before it becomes a `ParsedActivity`, so a damaged or crafted file
/// can neither stop the app (a distance of 1e30 meters once did, at every launch) nor put absurd
/// figures into training load, bests and statistics. A value outside its `Plausible` range is
/// dropped, as if the file hadn't carried it; a point whose time lies outside the window is
/// dropped whole.
nonisolated public enum ActivityPlausibility {

    public static func sanitized(_ content: ActivityFileContent, now: Date) -> ActivityFileContent {
        var result = content
        result.points = content.points.compactMap { point(of: $0, now: now) }
        if let start = content.start, !Plausible.isPast(start, now: now) { result.start = nil }
        result.lapStarts = content.lapStarts.filter { Plausible.isPast($0, now: now) }

        let seconds = 0...Plausible.maxActivitySeconds
        result.elapsedSeconds = Plausible.value(content.elapsedSeconds, in: seconds)
        result.movingSeconds = Plausible.value(content.movingSeconds, in: seconds)
        result.distanceMeters = Plausible.value(content.distanceMeters, in: 0...Plausible.maxDistanceMeters)
        result.ascentMeters = Plausible.value(content.ascentMeters, in: 0...Plausible.maxAscentMeters)
        result.averagePower = Plausible.value(content.averagePower, in: 0...Plausible.maxWatts)
        result.maxPower = Plausible.value(content.maxPower, in: 0...Plausible.maxWatts)
        result.averageHeartRate = Plausible.value(content.averageHeartRate, in: 0...Plausible.maxHeartRate)
        result.maxHeartRate = Plausible.value(content.maxHeartRate, in: 0...Plausible.maxHeartRate)
        result.averageCadence = Plausible.value(content.averageCadence, in: 0...Plausible.maxCadence)
        result.calories = Plausible.value(content.calories, in: 0...Plausible.maxCalories)
        return result
    }

    /// `point` with its unbelievable values dropped; nil when its time lies outside the window.
    static func point(of point: ActivityPoint, now: Date) -> ActivityPoint? {
        guard Plausible.isPast(point.time, now: now) else { return nil }
        var result = point
        let latitude = Plausible.value(point.latitude, in: -90...90)
        let longitude = Plausible.value(point.longitude, in: -180...180)
        // A position is both or neither.
        result.latitude = latitude == nil || longitude == nil ? nil : latitude
        result.longitude = latitude == nil || longitude == nil ? nil : longitude
        result.altitude = Plausible.value(point.altitude, in: Plausible.altitudeMeters)
        result.distance = Plausible.value(point.distance, in: 0...Plausible.maxDistanceMeters)
        result.speed = Plausible.value(point.speed, in: 0...Plausible.maxSpeed)
        result.heartRate = Plausible.value(point.heartRate, in: 0...Plausible.maxHeartRate)
        result.cadence = Plausible.value(point.cadence, in: 0...Plausible.maxCadence)
        result.power = Plausible.value(point.power, in: 0...Plausible.maxWatts)
        result.balanceLeft = Plausible.value(point.balanceLeft, in: 0...100)
        return result
    }
}
