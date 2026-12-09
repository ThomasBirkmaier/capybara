import Foundation
import CapybaraTraining

/// Display texts of imported activities (issue #592).
enum ActivityFormat {
    /// "Sun 1 Jun · 2:05 h · 61.2 km" — date, moving time, distance.
    static func caption(_ activity: ExternalActivity) -> String {
        var parts = [activity.startDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))]
        let seconds = activity.movingSeconds ?? activity.elapsedSeconds
        if seconds > 0 { parts.append(RideFormat.minutes(Int(clampingRounded: seconds))) }
        if let meters = activity.distanceMeters, meters > 0 { parts.append(kilometers(meters)) }
        return parts.joined(separator: " · ")
    }

    static func kilometers(_ meters: Double) -> String {
        Measurement(value: meters / 1_000, unit: UnitLength.kilometers)
            .formatted(.measurement(
                width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))
            ))
    }
}

extension ExternalActivity {
    /// The title, else one named after the sport.
    var displayName: String {
        name.isEmpty ? sport.label : name
    }
}

extension ActivitySport {
    var label: String {
        switch self {
        case .ride: String(localized: "Ride")
        case .indoorRide: String(localized: "Indoor ride")
        case .run: String(localized: "Run")
        case .walk: String(localized: "Walk")
        case .hike: String(localized: "Hike")
        case .swim: String(localized: "Swim")
        case .strength: String(localized: "Strength training")
        case .other: String(localized: "Other")
        }
    }

    var symbolName: String {
        switch self {
        case .ride, .indoorRide: "bicycle"
        case .run: "figure.run"
        case .walk: "figure.walk"
        case .hike: "figure.hiking"
        case .swim: "figure.pool.swim"
        case .strength: "dumbbell.fill"
        case .other: "figure.mixed.cardio"
        }
    }
}
