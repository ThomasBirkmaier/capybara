import Foundation

/// New ride templates a plan adds to the athlete's own library (issue #463): a fresh id that
/// isn't a built-in one, a name, at least one segment, positive durations and percentages.
/// Replacing one of the athlete's own templates by its id is allowed. Issue #856: `basedOn`
/// follows the lineage rules (`checkRideTemplateLineage`).
extension InterchangePlanValidator.Run {

    nonisolated mutating func checkRideTemplates() {
        var seen = Set<String>()
        for (index, template) in (plan.rideTemplates ?? []).enumerated() {
            let id = template.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let path = InterchangePlanPath.join("rideTemplates", id.isEmpty ? "[\(index)]" : id)
            if id.isEmpty {
                error(.invalidRideTemplate, path, "A ride template needs an \"id\".")
            } else if RideLibrary.ids().contains(id) {
                error(.invalidRideTemplate, path, "\"\(id)\" is a built-in template — choose another id.")
            } else if !seen.insert(id).inserted {
                error(.invalidRideTemplate, path, "The id \"\(id)\" is used twice.")
            }
            if template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                error(.invalidRideTemplate, path, "A ride template needs a name.")
            }
            if template.segments.isEmpty {
                error(.invalidRideTemplate, path, "A ride template needs at least one segment.")
            }
            for (segmentIndex, segment) in template.segments.enumerated() {
                checkTemplateSegment(segment, path: InterchangePlanPath.join(path, "segments[\(segmentIndex)]"))
            }
            // Issue #891: a template is a ride, so it lasts at most a day, like a plan's own ride.
            let total = template.segments.reduce(0) { $0.saturatingAdd(max(0, $1.seconds)) }
            if total > Plausible.maxRideSeconds {
                error(
                    .invalidRideTemplate, path,
                    "A ride template lasts at most \(Plausible.maxRideSeconds / 3_600) hours."
                )
            }
        }
        checkRideTemplateLineage()
    }

    /// One segment of a new template: a positive duration within 6 hours, percentages and a
    /// cadence a rider can hold, a power target for ERG, a valid heart-rate target.
    private nonisolated mutating func checkTemplateSegment(_ segment: RideTemplate.Segment, path: String) {
        if segment.seconds <= 0 {
            error(.invalidRideTemplate, path, "Duration must be greater than 0 seconds.")
        } else if segment.seconds > Plausible.maxSegmentSeconds {
            error(
                .invalidRideTemplate, path,
                "A segment lasts at most \(Plausible.maxSegmentSeconds / 3_600) hours."
            )
        }
        if let power = segment.power, power.lowerPercent <= 0 || power.upperPercent > 400 {
            error(.invalidRideTemplate, path, "Power percentages must be between 1 and 400.")
        }
        if segment.mode == .erg, segment.power == nil {
            error(.invalidRideTemplate, path, "An ERG segment needs a power target.")
        }
        if let cadence = segment.cadence,
           cadence.lower < 0 || cadence.upper > Double(Plausible.maxCadence) {
            error(
                .invalidRideTemplate, path,
                "Cadence must be between 0 and \(Plausible.maxCadence) rpm."
            )
        }
        checkHeartRate(segment, path: path)
        if segment.heartRateHold == true { checkHold(segment, path: path) }
    }

    /// Issue #936: a heart-rate hold segment holds a band of the LTHR (at most 94 %) for at least
    /// 20 minutes, starting from an ERG target of at most 75 % of the FTP.
    private nonisolated mutating func checkHold(_ segment: RideTemplate.Segment, path: String) {
        if segment.heartRatePercent == nil || segment.heartRateReference != .thresholdHeartRate {
            error(
                .invalidRideTemplate, path,
                "\"heartRateHold\" needs \"heartRatePercent\" of the LTHR "
                    + "(\"heartRateReference\": \"thresholdHeartRate\")."
            )
        } else if let range = segment.heartRatePercent, range.upper > HeartRateHold.maximumThresholdHeartRatePercent {
            error(
                .invalidRideTemplate, path,
                "\"heartRateHold\" holds at most \(Int(HeartRateHold.maximumThresholdHeartRatePercent)) % of the LTHR."
            )
        }
        let maximum = HeartRateHold.maximumShareOfThreshold * 100
        if segment.mode != .erg || segment.power?.reference != .threshold
            || (segment.power?.upperPercent ?? .infinity) > maximum {
            error(
                .invalidRideTemplate, path,
                "\"heartRateHold\" needs an ERG start target in % of the FTP, at most \(Int(maximum)) %."
            )
        }
        if segment.seconds < HeartRateHold.minimumSegmentSeconds {
            error(
                .invalidRideTemplate, path,
                "\"heartRateHold\" needs a segment of at least \(HeartRateHold.minimumSegmentSeconds / 60) minutes."
            )
        }
        if library.powerProfile?.value(.thresholdHeartRate) == nil {
            warning(
                .rideHoldWithoutThreshold, path,
                "No LTHR in the profile: this segment rides its start target until an LTHR is entered."
            )
        }
    }

    /// Issue #631: a heart-rate target in % of the maximum or of the LTHR, within what a heart can
    /// hold, and a reference only together with a target.
    private nonisolated mutating func checkHeartRate(_ segment: RideTemplate.Segment, path: String) {
        let onThreshold = segment.heartRateReference == .thresholdHeartRate
        if let range = segment.heartRatePercent {
            let limit: ClosedRange<Double> = onThreshold ? 40...120 : 30...100
            if !limit.contains(range.lower) || !limit.contains(range.upper) {
                let reference = onThreshold ? "the LTHR" : "the maximum heart rate"
                let bounds = "\(Int(limit.lowerBound))–\(Int(limit.upperBound))"
                error(.invalidRideTemplate, path, "Heart rate must be \(bounds) % of \(reference).")
            }
        } else if segment.heartRateReference != nil {
            error(.invalidRideTemplate, path, "\"heartRateReference\" needs a \"heartRatePercent\".")
        }
    }
}
