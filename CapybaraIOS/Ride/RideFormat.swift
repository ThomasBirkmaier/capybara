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

    /// A ridden day's result for its list row: "45 min · 182 W"; empty without either.
    @MainActor
    static func resultLine(_ day: TrainingDay) -> String {
        var parts: [String] = []
        if let seconds = day.rideResult?.durationSeconds ?? day.durationSeconds {
            parts.append(minutes(Int(clampingRounded: seconds)))
        }
        if let power = day.rideResult?.avgPower { parts.append("\(Int(clampingRounded: power)) W") }
        return parts.joined(separator: " · ")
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
    /// A heart-rate hold (#936) reads "40:00 · ♥ hold 76–81 % · 124–132 bpm · start 125 W".
    static func segmentLine(_ segment: RideSegment, profile: PowerProfile? = nil) -> String {
        var parts = [clock(segment.seconds)]
        if segment.holdsHeartRate {
            parts.append(RideHoldText.percentBand(segment, profile: profile).map {
                String(localized: "\($0) hold")
            } ?? String(localized: "♥ hold"))
            parts.append(RideHoldText.bpmBand(segment))
            if let start = segment.ergTarget {
                parts.append(String(localized: "start \(start) W"))
            }
            if let cadence = segment.cadence {
                parts.append(range(cadence, unit: TargetCorridor.Metric.cadence.unit, none: ""))
            }
            return parts.joined(separator: " · ")
        }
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

    /// Whether the day's plan holds the heart rate somewhere (#936): its own segments, else its
    /// library template's (a planned day keeps none of its own).
    @MainActor
    static func holdsHeartRate(_ day: TrainingDay) -> Bool {
        let segments = day.rideSegments
        if !segments.isEmpty { return segments.contains(where: \.holdsHeartRate) }
        return day.rideTemplate?.segments.contains { $0.heartRateHold == true } ?? false
    }
}
