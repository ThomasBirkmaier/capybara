import Foundation
import CapybaraTraining

/// Display formatting shared by the ride screens (issue #446).
enum RideFormat {
    /// "8:00", "1:02:30" — a segment or remaining duration.
    static func clock(_ seconds: Int) -> String {
        let value = max(seconds, 0)
        let hours = value / 3600
        let minutes = (value % 3600) / 60
        let secs = value % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// "50 min" — a whole ride.
    static func minutes(_ seconds: Int) -> String {
        String(localized: "\(Int(clampingRounded: Double(seconds) / 60)) min")
    }

    /// "250–270 W" / "Free" — a segment's power target for lists.
    static func range(_ range: TargetCorridor.Range?, unit: String, none: String) -> String {
        guard let range else { return none }
        let lower = Int(clampingRounded: range.lower)
        let upper = Int(clampingRounded: range.upper)
        let value = lower == upper ? "\(lower)" : "\(lower)–\(upper)"
        return unit.isEmpty ? value : "\(value) \(unit)"
    }

    /// "8:00 · 250–270 W · 88–95 rpm · 150–165 bpm" — one segment on a single line (PDF export).
    static func segmentLine(_ segment: RideSegment) -> String {
        var parts = [clock(segment.seconds)]
        if let power = segment.power {
            parts.append(range(power, unit: TargetCorridor.Metric.power.unit, none: ""))
        } else {
            parts.append(String(localized: "Free"))
        }
        if let cadence = segment.cadence {
            parts.append(range(cadence, unit: TargetCorridor.Metric.cadence.unit, none: ""))
        }
        if let heartRate = segment.heartRate {
            parts.append(range(heartRate, unit: TargetCorridor.Metric.heartRate.unit, none: ""))
        }
        return parts.joined(separator: " · ")
    }

    /// One-line summary for day lists: "Threshold 3 × 8 · 50 min".
    @MainActor
    static func daySummary(_ day: TrainingDay) -> String {
        let name = day.rideName.isEmpty ? String(localized: "Ride") : day.rideName
        let total = day.plannedRideSeconds
        return total > 0 ? "\(name) · \(minutes(total))" : name
    }
}
